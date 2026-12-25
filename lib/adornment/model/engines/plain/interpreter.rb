# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Plain
        # One field, or the items of a list field: what {Interpreter.validate} and the {Checks}
        # read. `failures` are prebuilt, by code: {Rejected} for a field, {Error} (path `[]`) for
        # list items, which {Checks::List} puts under the field and the index. `absent` is what a
        # missing key gives (the default, nil or the `missing` failure; `factory` is called
        # instead when set).
        # `validators`: a field's `Validates` methods, or an item's `validate:` ones; `owner`: the
        # class they are called on. `limit`: an `Any` value's `max_depth` (nil otherwise). `map_key`:
        # a map's key spec (its errors' path is {Map::KEY_PATH}); `item` is a list's items or a map's
        # values. `read_key`: a map in a casing, its String keys read into snake_case first ({Casing}).
        Spec = Data.define(:name, :key, :path, :checker, :exact, :coercer, :finite, :text, :constraints, :failures,
                           :absent, :factory, :nullable, :validators, :owner, :klass, :validator, :deeper, :item, :limit, :map_key, :read_key) do
          # @return [Object] the coerced value, or {INVALID} (always, in strict mode)
          def coerce(value) = coercer ? coercer.coerce(value) : INVALID

          # @return [Rejected, Error] the prebuilt failure of `code`
          def failure(code) = failures.fetch(code)

          # @param value [Object] the value as given (before coercion)
          # @return [Rejected, Error] the prebuilt type failure for what `value` is ({TypeFailures})
          def type_failure(value) = failures.fetch(:type).for(value)
        end

        # One class in one key style (`keys`). `max_depth` only for a class in a recursive cycle;
        # `known` (the declared keys) only for `extra: :forbid`; `texts`: the indexes of String, Time and Date
        # fields, whose values are stored frozen; `root`: the nodes of an input that is not a Hash.
        Plan = Data.define(:klass, :keys, :fields, :known, :max_depth, :depth_failure, :texts, :root)

        # The validation of one class: one loop over its fields.
        module Interpreter
          # @param plan [Plan]
          # @param input [Object]
          # @param depth [Integer]
          # @return [InstanceMethods, Failure]
          def self.validate(plan, input, depth)
            return plan.depth_failure if plan.max_depth && depth > plan.max_depth

            given = input
            input = Fields.entry(input)
            return Failure.new(plan.root, given, plan.klass, plan.keys) unless input

            fields = plan.fields
            values = ::Array.new(fields.size)
            errors = nil
            seen = 0
            i = 0
            while i < fields.size
              spec = fields[i]
              raw = input[spec.key]
              if (raw ? false : raw.nil?)
                seen += 1 if input.key?(spec.key)
                value = Fields.null(plan.klass, input, spec, depth)
              else
                seen += 1
                value = Fields.custom(plan.klass, spec.checker.check(raw, spec, depth), spec)
              end
              if Rejected === value then errors = value.into(errors)
              else values[i] = value
              end
              i += 1
            end
            errors = Extra.forbid(input, plan.known, errors) if plan.known && seen != input.size
            return Failure.new(errors, given, plan.klass, plan.keys) if errors

            plan.texts.each { |t| values[t] = Fields.frozen(values[t]) }
            plan.klass.allocate.__model_init(*values)
          end
        end

        # The validation of one value outside any class ({Engine.value_validator}): its checks alone.
        class ValueValidator
          # @param node [Hash] an IR type node
          # @param config [Hash] a schema's `config:`
          # @param casing [Symbol] one of {Casing::STYLES}
          # @param json [Boolean] whether the values come from JSON.parse
          def initialize(node, config, casing, json)
            renamed = casing unless casing == :declared
            @spec = Planner.new(nil, { config: config, recursive: false }, casing: renamed).value(node, json)
            @node = node
            @keys = renamed || :string
            freeze
          end

          # @return [Object, Failure] the value as a field stores it
          def validate(value)
            return if nil.equal?(value) && @spec.nullable

            result = @spec.checker.check(value, @spec, 0)
            Rejected === result ? Failure.new(result.into(nil), value, @node, @keys) : Fields.frozen_text(result)
          end
        end

        # Everything around a field's checks.
        module Fields
          class << self
            # A nil value: a missing key gives the default (nil included) or the `missing`
            # failure; an explicit nil passes for a nullable type (and goes to the field's
            # validators, which see input values, nil included), and fails the checks otherwise.
            def null(klass, input, spec, depth)
              if input.key?(spec.key)
                spec.nullable ? custom(klass, nil, spec) : spec.checker.check(nil, spec, depth)
              else
                spec.factory ? Frozen.copy(spec.factory.call) : spec.absent
              end
            end

            # The field's custom validators ({Validates}), on a value that passed its checks; a
            # String is frozen first, so a validator never sees the caller's mutable object.
            def custom(klass, value, spec)
              return value if !spec.validators || Rejected === value

              result = Validators.run(klass, spec.validators, frozen_text(value))
              CustomError === result ? Rejected.one(Validators.at(spec.path, result)) : result
            end

            # The entry guard: `input[key]` is right only for an exact Hash with no default, no
            # default proc and no identity comparison; any other Hash is read through a plain copy.
            # @return [Hash, nil] the Hash to read, or nil for an input that is not a Hash
            def entry(input)
              return input if ::Hash === input && input.instance_of?(::Hash) && ((dflt = input.default) ? false : dflt.nil?) &&
                              (input.default_proc ? false : true) && !input.compare_by_identity?

              Input.plain(input) if ::Hash === input
            end

            # A String, Time or Date as stored: frozen, and copied when the caller's is not. Any other
            # value as it is.
            def frozen_text(value) = (::String === value || Temporal.value?(value)) ? frozen(value) : value

            # A String field's value as stored: frozen (copied once the whole input is valid).
            def frozen(value) = value.frozen? ? value : value.dup.freeze
          end
        end

        # Builds a class's {Plan}s from its IR, once: specs and prebuilt errors, shared by both key
        # styles. It reads final values from the IR (constraints, `shown:`) and normalizes nothing.
        class Planner
          # [key style, JSON path] => the method a nested class is validated with.
          VALIDATORS = { [:string, false] => :__model_validate_str, [:symbol, false] => :__model_validate_sym,
                         [:string, true] => :__model_json_str, [:symbol, true] => :__model_json_sym }.freeze

          # @param klass [Class, nil] nil for a value outside any class ({#value})
          # @param ir [Hash] the class's {IR} (in a casing: {Casing.ir})
          # @param casing [Symbol, nil] the casing the plans read ({Casing}): its keys, its map keys
          #   read into snake_case, its nested classes' casing methods
          def initialize(klass, ir, casing: nil)
            @klass = klass
            @ir = ir
            @casing = casing
            @mode = ir[:config][:mode]
            @memo = {}
          end

          # @param style [Symbol] `:string` or `:symbol`
          # @param json [Boolean] the plan of what JSON.parse returned: map keys are converted to the
          #   key type in both modes ({Coerce::JSON_KEYS}), nested classes go their JSON way too
          # @return [Plan]
          def plan(style, json: false)
            config = @ir[:config]
            fields = @ir[:fields].map { |field| field_spec(field, style, json) }.freeze
            known = (Set.new(fields.map(&:key)).freeze if config[:extra] == :forbid)
            Plan.new(klass: @klass, keys: @casing || style, fields: fields, known: known, max_depth: (config[:max_depth] if @ir[:recursive]),
                     depth_failure: once(:depth) { depth_failure }, texts: fields.each_index.select { |i| fields[i].text || Temporal::KINDS.include?(@ir[:fields][i][:type][:kind]) }.freeze,
                     root: once(:root) { Failure.root(@klass) })
          end

          # @param node [Hash] an IR type node
          # @param json [Boolean] as in {#plan}
          # @return [Spec] a value's outside any class: its own errors have the path `[]`
          def value(node, json)
            record = ->(code, ctx = nil) { Rejected.one(Error.of(Checks::EMPTY_PATH, code, ctx)) }
            value_spec(node, :string, Checks::EMPTY_PATH, record, nil, 0, json)
          end

          private

          def once(*key) = @memo.fetch(key) { @memo[key] = yield }

          def depth_failure
            return unless @ir[:recursive]

            Failure.new([Error.of([].freeze, :depth_exceeded, depth_ctx)])
          end

          def field_spec(field, style, json)
            name = field[:name]
            path = once(:path, name) { [IR.step(field)].freeze }
            record = ->(code, ctx = nil) { once(:failure, name, code) { Rejected.one(Error.of(path, code, ctx)) } }
            absent = if field.key?(:default) then field[:default]
                     else record.(:missing)
                     end
            value_spec(field[:type], style, path, record, name, 0, json).with(
              name: name, key: style == :string ? -IR.key(field) : name, absent: absent, factory: field[:default_factory],
              validators: field[:validators]
            )
          end

          # The spec of one value, from its IR type node: a field's (before its field-only members),
          # or, at `depth` > 0, a list's items (path `[]`: the enclosing list puts their errors under
          # itself and the index).
          def value_spec(type, style, path, record, name, depth, json, key: false)
            kind = type[:kind]
            facts = Constraints::KINDS.fetch(kind)
            coercer = key ? Coerce.for_key(type, @mode, json) : Coerce.for(type, @mode, json, casing: @casing)
            failures = {}
            failures[:depth_exceeded] = record.(:depth_exceeded, depth_ctx) if kind == :any
            # A nested class reports its own `model_type` (its input is not a Hash).
            failures[:type] = TypeFailures.new(kind, Coerce.reads_text?(coercer), type[:format]) { |code, ctx| record.(code, ctx) } if Messages::TYPE_CODES.key?(kind)
            failures[:string_unicode] = record.(:string_unicode) if facts.text
            failures[:finite_number] = record.(:finite_number) if facts.finite
            failures[:duplicate_key] = record.(:duplicate_key) if key
            item = (value_spec(type[:item], style, Checks::EMPTY_PATH, item_record(name, depth + 1), name, depth + 1, json) if kind == :list)
            if kind == :map
              item = value_spec(type[:value], style, Checks::EMPTY_PATH, item_record(name, depth + 1), name, depth + 1, json)
              key_spec = value_spec(type[:key], style, Map::KEY_PATH, key_record(name, depth + 1), name, depth + 1, json, key: true)
            end
            Spec.new(name: nil, key: nil, path: path, checker: Checks::BY_KIND.fetch(kind), exact: Checks::EXACT[kind],
                     coercer: coercer, finite: facts.finite, text: facts.text, constraints: constraints(type, record),
                     failures: failures.freeze, absent: nil, factory: nil, nullable: type[:nullable],
                     validators: (type[:validators] unless type[:validators].empty?), owner: @klass, klass: type[:class],
                     validator: validator(style, json), deeper: !type[:class].nil? && @ir[:recursive] && IR.recursive?(type[:class]), item: item,
                     limit: (@ir[:config][:max_depth] if kind == :any), map_key: key_spec, read_key: kind == :map && !@casing.nil?)
          end

          # The method a nested class is validated with.
          def validator(style, json)
            return VALIDATORS.fetch([style, json]) unless @casing

            json ? :"__model_json_str_#{@casing}" : :"__model_validate_str_#{@casing}"
          end

          # A list item's errors, at `depth` in the field's type: path `[]`, put under the list and
          # the index by {Checks::List}.
          def item_record(name, depth) = ->(code, ctx = nil) { once(:item_failure, name, depth, code) { Error.of(Checks::EMPTY_PATH, code, ctx) } }

          # A map key's errors, at `depth`: path `[:"[key]"]`, put under the map and the key as given.
          def key_record(name, depth) = ->(code, ctx = nil) { once(:key_failure, name, depth, code) { Error.of(Map::KEY_PATH, code, ctx) } }

          # The `ctx` of `depth_exceeded`.
          def depth_ctx = once(:depth_ctx) { { max_depth: @ir[:config][:max_depth] }.freeze }

          def constraints(source, record)
            Constraints::OPTIONS.each_key.filter_map do |option|
              next unless source[:constraints].key?(option)

              stored = source[:constraints].fetch(option)
              code, ctx = Messages.constraint(option, stored, source[:shown].fetch(option))
              timeout = (record.(:pattern_timeout, Messages.timeout(stored)) if option == :pattern)
              Constraint.new(option, stored, record.(code, ctx), timeout)
            end.freeze
          end
        end
      end
    end
  end
end

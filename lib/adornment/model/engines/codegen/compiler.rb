# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # The codegen engine's compiler: compiles one DTO class's {IR} (and nothing else) into
        # generated Ruby source, and evaluates it on the class:
        #
        # - `__model_validate_str(input)` and `__model_validate_sym(input)`: one flat method per key style,
        #   the instance or a {Failure};
        # - `__model_json_str(input)` and `__model_json_sym(input)`: the same for what JSON.parse returned
        #   ({JSONInput}): no entry guard, no subclass copies, nested objects through their own
        #   `__model_json_*`;
        # - `__model_validate_to_h_str(input)` and `__model_validate_to_h_sym(input)`: `validate` and
        #   `to_h` in one pass (`validate_to_h`): the same checks and Failures, but valid input becomes
        #   the dumped Hash directly, with no instance, nested objects through their own
        #   `__model_validate_to_h_*`, and no frozen copies of Strings or lists (the Hash may hold the
        #   input's own; see {#direct?} for the fields that still build instances). Generated on their
        #   first call ({.install_to_h}), with their own table `MODEL_TD`: most classes never dump
        #   this way (adornment-api's parameter classes), and compiling them at boot cost 9-34% of
        #   adornment-api's `App.new`. The class's own source and `MODEL_T` are the same either way.
        #
        # The first four are the engine's {Engine::REQUIRED} methods; the instance is built with the
        # shared `__model_init` ({Shared::Initializer}), and every other method is the model's.
        #
        # What may be interpolated into the source (see docs/codegen-proposal.md, "Codegen safety"):
        # field names checked against {Attach::NAME} (again here; also as the key literals `"id"` and
        # `:id`), indexes, finite Integer/Float literals from {Literal.emit}, and fragments of this
        # gem's own frozen tables. Every other value (keys, paths, issues, sets, regexps, defaults,
        # coercers) sits in one frozen Array on the class, `MODEL_T`, referenced as `MODEL_T[index]`.
        # {Compiler.safe_source?} rejects any source with a quote other than a declared field's key
        # literal. The source is kept in `__model_source`; its line numbers are the backtrace's.
        #
        # Layout: the source is ERB templates (templates/*.rb.erb, compiled once by {Renderer}) filled
        # from views ({Views}). The templates do layout only; this class builds the views: every
        # table reference, literal and error is resolved here, in any order: {#ref} numbers the
        # table slots by key once every view is built. Its primitives:
        #
        # - the table reference: {#ref} (with {#once}, one object per key, so both key styles share
        #   a field's path, errors and constraint values);
        # - the key literal: {#key_literal};
        # - finite-number literal emission: {Literal.emit} (emitters.rb);
        # - the source safety check: {Compiler.safe_source?} and {#check_source!};
        # - the table and constant installation: {#install}, {#plans},
        #   {#install_constants}, {#label}. ({Compilation} builds the IR and calls {Engine.install}.)
        # @api private
        class Compiler
          # Generated validator => [key style, trusted, dump], in the order the methods are generated.
          VALIDATORS = {
            __model_validate_str: [:string, false, false],
            __model_json_str:     [:string, true, false],
            __model_validate_sym: [:symbol, false, false],
            __model_json_sym:     [:symbol, true, false]
          }.freeze
          # The dump validators, generated on first use: `to_h`'s Hash instead of the instance.
          TO_H_VALIDATORS = {
            __model_validate_to_h_str: [:string, false, true],
            __model_validate_to_h_sym: [:symbol, false, true]
          }.freeze
          # Dump validator => the validator of the same key style, used for the fields it cannot dump
          # directly ({#direct?}).
          INSTANCE_VALIDATORS = { __model_validate_to_h_str: :__model_validate_str, __model_validate_to_h_sym: :__model_validate_sym }.freeze
          # This gem's own objects, referred to by fixed names. They and the table are private
          # constants of the DTO class itself (constants on its singleton class, read from a
          # `class << self` body, measured ~25% slower under YJIT): DTO classes reserve names starting
          # with `MODEL_`.
          SHARED = { MODEL_INVALID: INVALID, MODEL_FAILURE: Failure,
                     MODEL_EXTRA: Extra, MODEL_NESTED: Nested, MODEL_INPUT: Input, MODEL_TEXT: Text,
                     MODEL_VALIDATORS: Validators, MODEL_CUSTOM_ERROR: CustomError, MODEL_FROZEN: Frozen, MODEL_MAP: Model::Map, MODEL_LIST: Model::List,
                     MODEL_DUMPER: Shared::Dumper, MODEL_TEMPORAL: Temporal, MODEL_CASING: Casing }.freeze
          # The table constant, and the dump validators' own.
          TABLE = :MODEL_T
          TO_H_TABLE = :MODEL_TD
          # The dump validators until their first call: each generates both, then calls itself again.
          # `%<params>s` and `%<args>s` add the depth of a recursive class.
          TO_H_STUBS = %w[str sym].map do |suffix|
            "def self.__model_validate_to_h_#{suffix}(%<params>s) = " \
              "::Adornment::Model::Engines::Codegen::Compiler.install_to_h(self).__model_validate_to_h_#{suffix}(%<args>s)\n"
          end.join.freeze
          # What a quote, a backquote, a percent literal or a heredoc looks like.
          LITERAL = /["'`]|%[qQwWiIrsx]?[^\w\s]|<<[~-]?\w/

          # One IR field, in declaration order: `v<index>` is its local variable.
          Plan = Data.define(:index, :name, :field, :emitter) do
            # The value may be nil (`Optional[...]`).
            def nullable = field[:type][:nullable]
            # `default: nil`: a missing key gives nil, which `v<index>` already is.
            def nil_default? = field.key?(:default) && field[:default].nil?
            def constraints = field[:type][:constraints]
            def factory? = field.key?(:default_factory)
            def default? = factory? || field.key?(:default)
            def default = factory? ? field[:default_factory] : field[:default]
            def nested_class = field[:type][:class]
            def validators = field[:validators]
            def list? = emitter.equal?(Emitters::LIST)
            def map? = emitter.equal?(Emitters::MAP)
            def item = field[:type][:item]
            def key = IR.key(field)
          end

          class << self
            # Whether `klass` is part of a recursive cycle ({IR.recursive?}). Only such classes get a
            # depth parameter and check; the code of every other class has neither.
            # @api private
            def recursive?(klass) = IR.recursive?(klass)

            # The final guard on generated source. A quote, backquote, percent literal or heredoc would
            # mean a value was printed. The only quotes allowed are the key literals {#key_literal}
            # prints, in their only two places, for the class's own field names:
            #
            #   input["<name>"]        input.key?("<name>")
            #
            # with `<name>` one of `names` (each already checked against {Attach::NAME}, and again
            # here). A casing's dump (`validate_to_wire`) also prints the keys it writes, only as the
            # keys of its result Hash, `{ "<key>" => v<index>, ... }`, each one of `written`. Those
            # exact occurrences are removed; any quote left fails.
            # @api private
            # @param source [String]
            # @param names [Array<String>] the declared field names
            # @param written [Array<String>] the keys a casing's dump writes
            # @return [Boolean]
            def safe_source?(source, names, written = [])
              return false unless (names + written).all? { |name| Field::KEY.match?(name) }

              unless names.empty?
                quoted = Regexp.union(names.map { |name| "\"#{name}\"" })
                source = source.gsub(/(?<=\binput\[)#{quoted}(?=\])|(?<=\binput\.key\?\()#{quoted}(?=\))/, "")
              end
              unless written.empty?
                quoted = Regexp.union(written.map { |name| "\"#{name}\"" })
                source = source.gsub(/(?<=\{ |, )#{quoted}(?= => v\d+[,} ])/, "")
              end
              !LITERAL.match?(source)
            end
          end

          # @param klass [Class]
          # @param ir [Hash] the class's {IR}
          # @param build_order [Random, nil] test-only: builds the views in an order shuffled with
          #   it (see {#in_build_order}); the source must not change
          # @param to_h [Boolean] compile the dump validators ({TO_H_VALIDATORS}, table {TO_H_TABLE})
          #   instead of the class's validators
          # @param casing [Symbol, nil] compile a casing ({Casing}) instead: with `ir` the class's IR
          #   in that casing ({Casing.ir}), its validators `__model_validate_str_<casing>` and
          #   `__model_json_str_<casing>` (table `MODEL_T_<CASING>`), map keys read into snake_case;
          #   with `wire:`, the class's own IR and its dump `__model_validate_to_wire_<casing>`
          #   (table `MODEL_TW_<CASING>`): the declared names read, the casing's keys written
          # @param wire [Boolean] see `casing`
          def initialize(klass, ir, build_order: nil, to_h: false, casing: nil, wire: false)
            @klass = klass
            @casing = casing
            @wire = wire
            @to_h = to_h || wire
            @ir = ir
            @config = klass.model_config
            @plans = plans
            @recursive = ir[:recursive]
            @build_order = build_order
            @objects = []
            @slots = {}.compare_by_identity
            @sort_keys = []
            @memo = {}
          end

          # The generated source of an already compiled class, rendered again without installing it
          # (with `build_order:`, its views built in a shuffled order).
          # @api private
          # @param klass [Class]
          # @param build_order [Random, nil]
          # @return [String]
          def self.source(klass, build_order: nil) = new(klass, klass.schema, build_order: build_order).send(:render)

          # Renders the source, checks it, and evaluates it on the class with its table constants;
          # then the dump validators' stubs ({TO_H_STUBS}).
          # @return [void]
          def install
            source = render
            check_source!(source, @plans.map(&:key))
            install_constants
            @klass.class_eval(source, "(adornment-model) #{label}", 1)
            @klass.instance_variable_set(:@__model_source, source.freeze)
            depth = @recursive
            @klass.class_eval(format(TO_H_STUBS, params: depth ? "input, depth = 0" : "input", args: depth ? "input, depth" : "input"),
                              "(adornment-model) #{label} validate_to_h stub", 1)
          end

          # Generates `klass`'s dump validators unless they are generated already: on the first call
          # of either one (its stub, {TO_H_STUBS}), under the compilation lock.
          # @api private
          # @param klass [Class] a compiled class of this engine
          # @return [Class] klass
          def self.install_to_h(klass)
            Compilation::LOCK.synchronize do
              new(klass, klass.schema, to_h: true).send(:install_to_h) unless klass.instance_variable_defined?(:@__model_to_h_source)
            end
            klass
          end

          # The dump of a casing until its first call: it generates the dump, then calls it again.
          WIRE_STUB = "def self.__model_validate_to_wire_%<casing>s(%<params>s) = " \
                      "::Adornment::Model::Engines::Codegen::Compiler.install_wire(self, :%<casing>s).__model_validate_to_wire_%<casing>s(%<args>s)\n"

          # Compiles a casing's validators on `klass` (from its IR in the casing), and the stub of its
          # dump ({WIRE_STUB}).
          # @api private
          # @param klass [Class] a compiled class of this engine
          # @param ir [Hash] its IR in the casing ({Casing.ir})
          # @param casing [Symbol]
          # @return [void]
          def self.install_casing(klass, ir, casing)
            new(klass, ir, casing: casing).send(:install_variant)
            depth = ir[:recursive]
            klass.class_eval(format(WIRE_STUB, casing: casing, params: depth ? "input, depth = 0" : "input", args: depth ? "input, depth" : "input"),
                             "(adornment-model) #{MODULE_NAME.bind_call(klass) || 'anonymous DTO class'} validate_to_wire_#{casing} stub", 1)
          end

          # Generates `klass`'s dump of a casing unless it is generated already: on the first call of
          # its stub, under the compilation lock.
          # @api private
          # @param klass [Class]
          # @param casing [Symbol]
          # @return [Class] klass
          def self.install_wire(klass, casing)
            Compilation::LOCK.synchronize do
              unless klass.instance_variable_defined?(:"@__model_wire_source_#{casing}")
                new(klass, klass.schema, casing: casing, wire: true).send(:install_variant)
              end
            end
            klass
          end

          private

          # A casing's validators, or its dump: evaluated with a table of their own.
          def install_variant
            source = render
            check_source!(source, @plans.map(&:key), @wire ? written_keys : [])
            table = table_constant
            raise DefinitionError, "#{label} defines #{table}; DTO classes reserve constants starting with MODEL_" if @klass.const_defined?(table, false)

            @klass.const_set(table, @table.freeze)
            @klass.send(:private_constant, table)
            what = @wire ? "validate_to_wire_#{@casing}" : "casing #{@casing}"
            @klass.class_eval(source, "(adornment-model) #{label} #{what}", 1)
            @klass.instance_variable_set(:"@__model_#{@wire ? 'wire' : 'casing'}_source_#{@casing}", source.freeze)
          end

          # The keys a casing's dump writes, in field order.
          def written_keys = @plans.map { |plan| Casing.key(@klass, plan.field, @casing) }

          # The constant of the table the source refers to.
          def table_constant
            if @wire then :"MODEL_TW_#{@casing.upcase}"
            elsif @casing then :"MODEL_T_#{@casing.upcase}"
            elsif @to_h then TO_H_TABLE
            else TABLE
            end
          end

          # The validators this compiler generates, as {VALIDATORS}: name => [key style, trusted, dump].
          def validator_list
            if @wire then { :"__model_validate_to_wire_#{@casing}" => [:string, false, true] }
            elsif @casing then { :"__model_validate_str_#{@casing}" => [:string, false, false], :"__model_json_str_#{@casing}" => [:string, true, false] }
            elsif @to_h then TO_H_VALIDATORS
            else VALIDATORS
            end
          end

          # The casing the input's keys are in (nil: the declared names; a casing's dump reads those).
          def input_casing = (@casing unless @wire)

          def install_to_h
            source = render
            check_source!(source, @plans.map(&:key))
            raise DefinitionError, "#{label} defines #{TO_H_TABLE}; DTO classes reserve constants starting with MODEL_" if @klass.const_defined?(TO_H_TABLE, false)

            @klass.const_set(TO_H_TABLE, @table.freeze)
            @klass.send(:private_constant, TO_H_TABLE)
            @klass.class_eval(source, "(adornment-model) #{label} validate_to_h", 1)
            Compilation.bind_validate_to_h(@klass) # the alias still names the stub, which takes the lock
            @klass.instance_variable_set(:@__model_to_h_source, source.freeze)
          end

          # --- primitives: table and constant installation ----------------------------------------

          def install_constants
            constants = SHARED.merge(TABLE => @table.freeze)
            taken = constants.keys.select { |name| @klass.const_defined?(name, false) }
            raise DefinitionError, "#{label} defines #{taken.join(', ')}; DTO classes reserve constants starting with MODEL_" unless taken.empty?

            constants.each { |name, value| @klass.const_set(name, value) }
            @klass.send(:private_constant, *constants.keys)
          end

          # The class's name for messages and the backtrace file label, never for the source: Module's
          # own `name`, since a class may override `name` and `inspect`.
          def label = MODULE_NAME.bind_call(@klass) || "anonymous DTO class"

          MODULE_NAME = Module.instance_method(:name)
          private_constant :MODULE_NAME

          # --- primitive: the source safety check (see {Compiler.safe_source?}) ------------------

          def check_source!(source, names, written = [])
            return if Compiler.safe_source?(source, names, written)

            raise DefinitionError, "#{label}: internal error: generated source failed the safety check"
          end

          def plans
            @ir[:fields].each_with_index.map do |field, index|
              name = field[:name]
              raise DefinitionError, "#{label}: field name #{name.inspect} is not an identifier" unless Attach::NAME.match?(name)

              Plan.new(index: index, name: name, field: field, emitter: Emitters::BY_KIND.fetch(field[:type][:kind]))
            end
          end

          # --- primitive: the table reference ---------------------------------------------------

          # The source reference to the value under `key` (built once by the block, as {#once}) in the
          # table: `MODEL_T[index]`. One slot per object (identity). The index is not known yet: `ref`
          # returns a placeholder, and {#number_slots} numbers the slots once every view is built, by
          # their keys (the field index first, so a field's slots stay together), never by the order
          # of the calls. An object under several keys takes its smallest.
          def ref(*key, &build)
            value = once(*key, &build)
            id = @slots[value] ||= (@objects << value).size - 1
            sort_key = [key.find { |part| part.is_a?(Integer) } || -1, key.inspect]
            @sort_keys[id] = sort_key if @sort_keys[id].nil? || (sort_key <=> @sort_keys[id]).negative?
            "MODEL_T[ref#{id}]"
          end

          # Numbers the slots by their keys, builds the table in that order, and puts the numbers
          # into the source.
          # @return [String] `source` with every placeholder replaced
          def number_slots(source)
            order = @objects.each_index.sort_by { |id| @sort_keys[id] }
            index = Array.new(order.size)
            order.each_with_index { |id, slot| index[id] = slot }
            @table = order.map { |id| @objects[id] }
            table = table_constant
            source.gsub(/MODEL_T\[ref(\d+)\]/) { "#{table}[#{index[Regexp.last_match(1).to_i]}]" }
          end

          # `list` (pairs) in the order its entries are built: as given, or shuffled for a test.
          def in_build_order(list) = @build_order ? list.to_a.shuffle(random: @build_order) : list.to_a

          # One object per key, built once: both key styles share a field's path, errors and
          # constraint values. ({#ref} keys its objects the same way.)
          def once(*key) = @memo.fetch(key) { @memo[key] = yield }

          # --- primitive: the key literal -------------------------------------------------------

          # A field's key as a literal: `"id"` or `:id`. The one exception to "values go through the
          # table": the text is the field name, checked against {Attach::NAME} (no quote, backslash or
          # `#`), and a literal key compiles to `opt_aref_with`, one specialized Hash lookup, where
          # `input[MODEL_T[i]]` measured ~20% slower on valid flat input under YJIT.
          def key_literal(plan, style)
            name = style == :string ? plan.key : plan.name.name
            unless (style == :string ? Field::KEY : Attach::NAME).match?(name)
              raise DefinitionError, "#{label}: field name #{name.inspect} is not an identifier"
            end

            style == :string ? "\"#{name}\"" : ":#{name}"
          end

          # --- the views, in source order ---------------------------------------------------------

          # @return [String] the whole generated source
          def render
            source = Renderer.instance.render_source(Views::Source.new(mode: @config.mode, extra: @config.extra, keys: @config.keys,
                                                                       validators: validator_views(validator_list)))
            number_slots(source)
          end

          # Each generated validator of `list` ({VALIDATORS} or {TO_H_VALIDATORS}), in order.
          def validator_views(list)
            built = in_build_order(list).to_h { |name, (style, trusted)| [name, validator_view(name, style, trusted)] }
            list.keys.map { |name| built.fetch(name) }
          end

          # Whether the views built for validator `name` dump (`to_h`'s values) rather than build
          # instances. Nested views read it from the name they are given.
          def dump?(name) = TO_H_VALIDATORS.key?(name) || (@wire && validator_list.key?(name))

          def validator_view(name, style, trusted)
            depth_failure = if @recursive
                              ref(:depth) { Failure.new([Error.of([].freeze, :depth_exceeded, depth_ctx)]) }
                            end
            built = in_build_order(@plans.map { |plan| [plan.index, plan] }).to_h { |i, plan| [i, field_view(plan, name, style, trusted)] }
            fields = @plans.map { |plan| built.fetch(plan.index) }
            dump = dump?(name)
            forbid_keys = (ref(:keys, style) { Set.new(@plans.map { |p| style == :string ? -p.key : p.name }).freeze } if @config.extra == :forbid)
            Views::Validator.new(name: name, params: @recursive ? "input, depth = 0" : "input", depth_failure: depth_failure,
                                 root: ref(:root) { Failure.root(@klass) }, keys: ":#{input_casing || style}",
                                 max_depth: Literal.emit(@config.max_depth), trusted: trusted, forbid_keys: forbid_keys, fields: fields,
                                 freeze_vars: dump ? [] : @plans.select { |p| p.emitter.freeze_copy }.map { |p| "v#{p.index}" },
                                 conversions: dump ? @plans.map { |p| conversion(p) }.compact : [],
                                 result: dump ? dumped_result : "allocate.__model_init(#{@plans.map { |p| "v#{p.index}" }.join(', ')})")
          end

          # The dumped Hash, without the fields left {Unset}.
          def dumped_result
            pairs = @wire ? written_keys.each_with_index.map { |key, i| "\"#{key}\" => v#{i}" } : @plans.map { |p| "#{p.name.name}: v#{p.index}" }
            hash = "{ #{pairs.join(', ')} }"
            @plans.any? { |plan| Unset.equal?(plan.field[:default]) } ? "MODEL_DUMPER.given(#{hash})" : hash
          end

          # --- dump validators (`validate_to_h`) ------------------------------------------------

          # Whether a dump validator handles the field directly: nested values through their classes'
          # dump validators, Strings and lists kept as given. Not when a custom validator sees a list,
          # a map or a nested value (it gets the frozen copy or the instance `validate` gives it), or
          # the field holds an `Any` (dumped by its own rules): such a field is validated as `validate`
          # does, then converted as `to_h` does ({#conversion}). A String a validator sees is frozen
          # first either way. A field whose default holds an instance is dumped on its absent path
          # ({#absent}).
          def direct?(plan)
            type = plan.field[:type]
            !(plan.validators && CONTAINERS.include?(type[:kind])) && !validators_see_container?(type) && !contains?(type, :any) && !contains?(type, :any_of)
          end

          # The kinds whose values a dump validator keeps or builds differently from `validate`.
          CONTAINERS = %i[dto list map].freeze
          private_constant :CONTAINERS

          # Whether a node, or a list item or map value below it (not inside a nested class), is of `kind`.
          def contains?(node, kind)
            return true if node[:kind] == kind

            case node[:kind]
            when :list then contains?(node[:item], kind)
            when :map then contains?(node[:value], kind)
            else false
            end
          end

          # Whether a validator of the node, or of a list item or map value below it, sees a list, a
          # map or a nested value. (Map keys are scalars.)
          def validators_see_container?(node)
            return true if !node[:validators].empty? && CONTAINERS.include?(node[:kind])

            case node[:kind]
            when :list then validators_see_container?(node[:item])
            when :map then validators_see_container?(node[:value])
            else false
            end
          end

          # The line converting a validated value, after every check, or nil. A field the dump does not
          # handle directly ({#direct?}) is converted as `to_h` does (Dumper.value: nested instances
          # dumped by their declared class, lists and maps copied, `Any` values dumped by their own),
          # or, in a casing's dump, as `to_wire` does ({Casing.dump}). In a casing's dump, the map keys
          # of a field handled directly are written in the casing ({Casing.rekey}).
          def conversion(plan)
            i = plan.index
            type = plan.field[:type]
            if !direct?(plan)
              @wire ? "v#{i} = MODEL_CASING.dump(#{ref(:type, i) { type }}, v#{i}, :#{@casing})" : "v#{i} = MODEL_DUMPER.value(#{ref(:type, i) { type }}, v#{i})"
            elsif @wire && Casing.map_inside?(type)
              "v#{i} = MODEL_CASING.rekey(#{ref(:type, i) { type }}, v#{i}, :#{@casing})"
            end
          end

          # The method a dump validator dumps an instance it is given with: `to_h`'s, or the casing's.
          def dump_method = @wire ? "__model_to_wire_#{@casing}" : "__model_dump"

          # An optional field's missing-key shape, by [has a default, extra: :forbid] (with forbid, a
          # present nil counts as seen). A required field is always `:required`.
          OPTIONAL_SHAPES = { [false, false] => :optional, [false, true] => :optional_seen,
                              [true, false] => :optional_default, [true, true] => :optional_default_seen }.freeze
          # Field kind => the method building the view of its value code (`checks`, `nested`, `list`).
          VALUES = { dto: :dto_value, list: :list_value, map: :map_value }.freeze
          private_constant :OPTIONAL_SHAPES, :VALUES

          def field_view(plan, name, style, trusted)
            i = plan.index
            v = "v#{i}"
            key = key_literal(plan, style)
            path = once(:path, i) { [IR.step(plan.field)].freeze }
            # A dump validator validates the fields it cannot dump directly as `validate` does.
            name = (@wire ? :__model_validate_str : INSTANCE_VALIDATORS.fetch(name)) if dump?(name) && !direct?(plan)
            parts = in_build_order(absent: -> { absent(plan, path, dump?(name)) },
                                   value: -> { send(VALUES.fetch(plan.field[:type][:kind], :scalar_value), plan, path, name, trusted) },
                                   validators: -> { custom_validators(plan, path) if plan.validators }).to_h { |part, build| [part, build.call] }
            absent = parts[:absent]
            forbid = @config.extra == :forbid
            # A nullable field's nil branch: a given nil goes to the field's validators (they see
            # input values, nil included), a missing key gives the default or the missing error.
            shape = if !plan.nullable then :required
                    elsif plan.validators then :nullable_validated
                    else OPTIONAL_SHAPES.fetch([!absent.nil?, forbid])
                    end
            missing = Views::Missing.new(shape: shape, var: v, key: key, absent: absent, seen: forbid,
                                         validators: (parts[:validators] if shape == :nullable_validated))
            Views::Field.new(comment: field_comment(plan), var: v, key: key, missing: missing, forbid: forbid, errors_before: ("b#{i}" if plan.validators), **parts[:value],
                             validators: parts[:validators])
          end

          # What a missing key gives: the default (nothing for `default: nil`: `v` is nil already), or
          # the missing error. In a dump validator, a default that may hold an instance is dumped
          # (Dumper.value): any factory's result of a type with nested classes, and a fixed default
          # that `to_h` would change.
          def absent(plan, path, dump)
            i = plan.index
            v = "v#{i}"
            # A casing's dump writes every default as `to_wire` does: a map default's keys too (a map
            # field handled directly is written again after the checks: the casings are idempotent).
            dumped = if @wire then plan.default? && !plan.nil_default?
                     else dump && (plan.factory? ? contains?(plan.field[:type], :dto) : plan.default? && !plan.nil_default? && !Shared::Dumper.value(plan.field[:type], plan.default).eql?(plan.default))
                     end
            default = if plan.factory? then "MODEL_FROZEN.copy(#{ref(:default, i) { plan.default }}.call)"
                      elsif plan.default? && !plan.nil_default? then ref(:default, i) { plan.default }
                      end
            if default && dumped && @wire then "#{v} = MODEL_CASING.dump(#{ref(:type, i) { plan.field[:type] }}, #{default}, :#{@casing})"
            elsif default && dumped then "#{v} = MODEL_DUMPER.value(#{ref(:type, i) { plan.field[:type] }}, #{default})"
            elsif default then "#{v} = #{default}"
            elsif plan.nil_default? then nil
            else "(errors ||= []) << #{field_record(i, path).(:missing)} # missing"
            end
          end

          # The comment line of a field: this gem's names only (the emitter key, option names checked
          # against the constraint table), never declared values or a type's own `inspect`.
          def field_comment(plan)
            notes = Emitters::TESTS.keys.select { |option| plan.constraints.key?(option) }
            notes << item_note(plan.item) if plan.list?
            notes << map_note(plan.field[:type]) if plan.map?
            notes << (plan.default? ? :optional : :nullable) if plan.nullable && plan.field[:type][:kind] != :any
            notes << (plan.factory? ? :default_factory : :default) if plan.default? && !plan.nil_default?
            notes << :validators if plan.validators
            "#{plan.name}: #{plan.emitter.key}#{" (#{notes.join(', ')})" unless notes.empty?}"
          end

          # `items(integer gt)`, `items(list items(string min_length validators))`: a list's items in a
          # field comment, by this gem's names only.
          def item_note(node) = :"items(#{type_note(node)})"

          # `keys(string pattern) values(integer gt)`: a map's keys and values in a field comment.
          def map_note(node) = :"keys(#{type_note(node[:key])}) values(#{type_note(node[:value])})"

          # A node's kind and what it has, by this gem's names only.
          def type_note(node)
            notes = Emitters::TESTS.keys.select { |option| node[:constraints].key?(option) }
            notes << item_note(node[:item]) if node[:kind] == :list
            notes << map_note(node) if node[:kind] == :map
            notes << :validators unless node[:validators].empty?
            notes << :nullable if node[:nullable] && node[:kind] != :any
            "#{Emitters::BY_KIND.fetch(node[:kind]).key}#{" #{notes.join(' ')}" unless notes.empty?}"
          end

          # `record.(code, ctx)`: the expression of the error a value records, precompiled and frozen
          # under `key` (shared by both key styles) with `path`, and put under the field and the
          # indexes by `wrap`. `record.(:type, select: [kind, coerced, raw])`: the type error chosen
          # by what the value given (`raw`, a local) is, from one precompiled {TypeFailures}.
          def recorder(key, path, wrap = nil)
            lambda do |code, ctx = nil, select: nil|
              expr = if select
                       kind, coerced, raw, formats = select
                       "#{ref(*key, :types, kind, coerced) { TypeFailures.new(kind, coerced, formats) { |each, ctx| Error.of(path, each, ctx) } }}.for(#{raw})"
                     else
                       ref(*key, code) { Error.of(path, code, ctx) }
                     end
              wrap ? wrap.(expr) : expr
            end
          end

          # The error a field records: frozen, precompiled, shared by both key styles.
          def field_record(i, path) = recorder([:error, i], path)

          # The error of an item at `depth` (1: the field's items) records: nodes putting the field and
          # every index before the item's own precompiled error (path `[]`). `levels`: each level's
          # index expression (see {#item_wrap}).
          def item_record(i, path, depth = 1, levels = list_levels(i, depth))
            recorder(depth == 1 ? [:item_error, i] : [:item_error, i, depth], [].freeze, item_wrap(i, path, depth, levels))
          end

          # The error of a map key at `depth` records: under the field and every index, the key's own
          # precompiled error (path `[:"[key]"]`).
          def key_record(i, path, depth, levels) = recorder([:key_error, i, depth], Model::Map::KEY_PATH, item_wrap(i, path, depth, levels))

          # The `ctx` of `depth_exceeded`.
          def depth_ctx = once(:depth_ctx) { { max_depth: @config.max_depth }.freeze }

          # `->(inner) { "MODEL_NESTED.new(PATH, i0, MODEL_NESTED.new([], i0_2, inner))" }`: an item
          # error's expression under the field and the index of each level down to `depth`. `levels`
          # holds each level's index: a list's `i0`, a map's key as given, `MODEL_MAP.at(g0)`.
          def item_wrap(i, path, depth, levels = list_levels(i, depth))
            lambda do |inner|
              (2..depth).reverse_each.reduce(inner) { |expr, d| "MODEL_NESTED.new(#{ref(:empty_path) { [].freeze }}, #{levels[d - 1]}, #{expr})" }
                        .then { |expr| "MODEL_NESTED.new(#{ref(:path, i) { path }}, #{levels[0]}, #{expr})" }
            end
          end

          # The index expressions of `depth` levels of lists: `i0`, `i0_2`, ...
          def list_levels(i, depth) = (1..depth).map { |d| "i#{suffix(i, d)}" }

          # The locals' suffix of a loop over items at `depth`: the field's index, then `_<depth>` below
          # the first level (`x0`, `x0_2`, ...).
          def suffix(i, depth) = depth == 1 ? i.to_s : "#{i}_#{depth}"

          def scalar_value(plan, path, _name, trusted)
            i = plan.index
            { checks: value_checks(plan.field[:type][:kind], plan.field[:type], "v#{i}", trusted, [:field, i], field_record(i, path)),
              nested: nil, list: nil, map: nil }
          end

          def dto_value(plan, path, name, trusted)
            i = plan.index
            v = "v#{i}"
            { checks: [], list: nil, map: nil,
              nested: nested_call(plan.nested_class, i, v, name, trusted, false) { "MODEL_NESTED.new(#{ref(:path, i) { path }}, nil, #{v})" } }
          end

          # A list: the Array check, then max_items and min_items (with Array's own `size`) before any
          # item is looked at, then one loop. (JSON.parse returns exact Arrays, so only Ruby input
          # copies an Array subclass, in C, before its `[]` runs.)
          def list_value(plan, path, name, trusted)
            i = plan.index
            v = "v#{i}"
            checks = list_checks(plan.field[:type], v, field_record(i, path))
            { checks: checks, nested: nil, list: Views::List.new(copy: !trusted, **list_loop(plan.item, i, 1, v, path, name, trusted)), map: nil }
          end

          # A map: the Hash check, then max_entries and min_entries before any entry, then one loop.
          def map_value(plan, path, name, trusted)
            i = plan.index
            v = "v#{i}"
            { checks: map_checks(plan.field[:type], v, field_record(i, path)), nested: nil, list: nil,
              map: map_loop(plan.field[:type], i, 1, v, path, name, trusted, []) }
          end

          # The checks of a list value `v` (the field, or an item that is a list): the Array check, then
          # `max_items` and `min_items`.
          def list_checks(node, v, record)
            checks = [Views::Check.new(test: "!#{format(Emitters::LIST.check, v: v)}", record: record.(:list_type), code: :list_type)]
            %i[max_items min_items].each do |option|
              next unless node[:constraints].key?(option)

              limit = node[:constraints][option]
              code, ctx = Messages.constraint(option, limit, node[:shown][option])
              checks << Views::Check.new(test: "!(#{format(Emitters::TESTS.fetch(option), v: v, c: Literal.emit(limit))})",
                                         record: record.(code, ctx), code: code)
            end
            checks
          end

          # The checks of a map value `v` (the field, an item or a map value): the Hash check, then
          # `max_entries` and `min_entries`.
          def map_checks(node, v, record)
            checks = [Views::Check.new(test: "!#{format(Emitters::MAP.check, v: v)}", record: record.(:dict_type), code: :dict_type)]
            %i[max_entries min_entries].each do |option|
              next unless node[:constraints].key?(option)

              limit = node[:constraints][option]
              code, ctx = Messages.constraint(option, limit, node[:shown][option])
              checks << Views::Check.new(test: "!(#{format(Emitters::TESTS.fetch(option), v: v, c: Literal.emit(limit))})",
                                         record: record.(code, ctx), code: code)
            end
            checks
          end

          # The loop over the entries of `map` (a local), at `depth`: the key's checks with the key
          # coercer of the path (the mode's; on the JSON path, {Coerce::JSON_KEYS} in both modes), its
          # validators and the duplicate error, then the value's code ({#value_view}). `outer`: the
          # index expressions of the enclosing levels; this level's is the key as given.
          def map_loop(node, i, depth, map, path, name, trusted, outer)
            s = suffix(i, depth)
            key = "k#{s}"
            given = "g#{s}"
            x = "x#{s}"
            levels = [*outer, "MODEL_MAP.at(#{given})"]
            key_node = node[:key]
            record = key_record(i, path, depth, levels)
            coercer = trusted ? Coerce::JSON_KEYS.fetch(key_node[:kind]) : Coerce::TABLES.fetch(@config.mode)[key_node[:kind]]
            key_checks = value_checks(key_node[:kind], key_node, key, trusted, [:key, i, depth], record, key_coercer: [coercer, trusted])
            key_validators = unless key_node[:validators].empty?
                               Views::CustomValidators.new(var: key, errors_before: "e#{s}", guard: true, freeze: Emitters::BY_KIND.fetch(key_node[:kind]).freeze_copy, skip_nil: false,
                                                           validators: ref(:key_validators, i, depth) { key_node[:validators] },
                                                           record: item_wrap(i, path, depth, levels).("MODEL_VALIDATORS.at(#{ref(:key_path) { Model::Map::KEY_PATH }}, #{key})"))
                             end
            Views::Map.new(map: map, keys: "ks#{s}", values: "vs#{s}", out: "h#{s}", changed: "c#{s}", index: "i#{s}", size: "n#{s}", key: key, given: given,
                           var: x, errors_before: "e#{s}", key_checks: key_checks, key_validators: key_validators,
                           duplicate: record.(:duplicate_key),
                           value: value_view(node[:value], i, depth, x, path, name, trusted, levels),
                           value_validators: item_validators(node[:value], i, depth, x, path, levels), dump: dump?(name),
                           read_key: !input_casing.nil? && !dump?(name))
          end

          # A map value's code, by the value node's kind: a nested class's call, a list's or a map's
          # checks and loop, or a scalar's (or Any's) checks; nil first when the value may be nil.
          def value_view(node, i, depth, x, path, name, trusted, levels)
            record = item_record(i, path, depth, levels)
            nullable = node[:nullable] && node[:kind] != :any
            nil_check = (Views::Check.new(test: "(#{x} ? false : #{x}.nil?)", record: nil, code: :nil) if nullable)
            case node[:kind]
            when :dto
              call = nested_call(node[:class], i, x, name, trusted, true) { item_wrap(i, path, depth, levels).(x) }
              Views::Value.new(var: x, checks: [], nested: call, nullable: nullable, list: nil, map: nil, freeze: false)
            when :list
              Views::Value.new(var: x, checks: [*nil_check, *list_checks(node, x, record)], nested: nil, nullable: nullable,
                               list: Views::List.new(copy: !trusted, **list_loop(node[:item], i, depth + 1, x, path, name, trusted, levels)), map: nil, freeze: false)
            when :map
              Views::Value.new(var: x, checks: [*nil_check, *map_checks(node, x, record)], nested: nil, nullable: nullable, list: nil,
                               map: map_loop(node, i, depth + 1, x, path, name, trusted, levels), freeze: false)
            else
              scope = depth == 1 ? [:item, i] : [:item, i, depth]
              Views::Value.new(var: x, checks: [*nil_check, *value_checks(node[:kind], node, x, trusted, scope, record)], nested: nil, nullable: nullable,
                               list: nil, map: nil, freeze: !dump?(name) && Emitters::BY_KIND.fetch(node[:kind]).freeze_copy)
            end
          end

          # The loop over the items of `list` (a local), at `depth` (1: the field's items), by the item
          # node's kind: `{ dto:, scalar:, list:, map: }` with one of them set (`list:` for items that
          # are lists or maps). `outer`: the index expressions of the enclosing levels.
          def list_loop(node, i, depth, list, path, name, trusted, outer = list_levels(i, depth - 1))
            s = suffix(i, depth)
            x = "x#{s}"
            levels = [*outer, "i#{s}"]
            locals = { list: list, out: "o#{s}", index: "i#{s}", size: "n#{s}", dump: dump?(name) }
            validators = item_validators(node, i, depth, x, path, levels)
            # A nullable item: nil passes, before any check (and no item validator sees it). An Any item's
            # nil is a value like any other.
            nil_check = (Views::Check.new(test: "(#{x} ? false : #{x}.nil?)", record: nil, code: :nil) if node[:nullable] && node[:kind] != :any)
            case node[:kind]
            when :dto
              call = nested_call(node[:class], i, x, name, trusted, true) { item_wrap(i, path, depth, levels).(x) }
              { dto: Views::ListDto.new(**locals, call: call, validators: validators, nullable: node[:nullable]), scalar: nil, list: nil, map: nil }
            when :list
              inner = list_loop(node[:item], i, depth + 1, x, path, name, trusted, levels)
              { dto: nil, scalar: nil, map: nil, list: Views::ListList.new(**locals, item: x, checks: [*nil_check, *list_checks(node, x, item_record(i, path, depth, levels))], copy: !trusted,
                                                                         inner: Views::List.new(copy: false, **inner), validators: validators) }
            when :map
              inner = Views::List.new(copy: false, dto: nil, scalar: nil, list: nil, map: map_loop(node, i, depth + 1, x, path, name, trusted, levels))
              { dto: nil, scalar: nil, map: nil, list: Views::ListList.new(**locals, item: x, checks: [*nil_check, *map_checks(node, x, item_record(i, path, depth, levels))], copy: false,
                                                                         inner: inner, validators: validators) }
            else
              scope = depth == 1 ? [:item, i] : [:item, i, depth]
              checks = [*nil_check, *value_checks(node[:kind], node, x, trusted, scope, item_record(i, path, depth, levels))]
              { dto: nil, list: nil, map: nil, scalar: Views::ListScalar.new(**locals, item: x, checks: checks, freeze_copy: !dump?(name) && Emitters::BY_KIND.fetch(node[:kind]).freeze_copy,
                                                                   coerced: node[:kind] == :any || !Coerce.for(node, @config.mode, trusted, casing: input_casing).nil?, validators: validators) }
            end
          end

          # An item node's own validators (`validate:` in `List[...]`), or nil: run on an item that
          # recorded no error, the error put under the list and the index.
          def item_validators(node, i, depth, x, path, levels = list_levels(i, depth))
            return if node[:validators].empty?

            Views::CustomValidators.new(var: x, errors_before: "e#{suffix(i, depth)}", guard: true, freeze: Emitters::BY_KIND.fetch(node[:kind]).freeze_copy, skip_nil: node[:nullable] && node[:kind] != :any,
                                        validators: ref(:item_validators, i, depth) { node[:validators] },
                                        record: item_wrap(i, path, depth, levels).("MODEL_VALIDATORS.at(#{ref(:empty_path) { [].freeze }}, #{x})"))
          end

          # A call into `klass`'s generated validator `name`. Between two recursive classes the depth
          # goes one down; a call into a class outside any cycle passes none. Trusted (JSON) values are
          # never instances, so they are not guarded. The block gives the recorded error, after the
          # class's reference.
          def nested_call(klass, i, var, name, trusted, item)
            klass_ref = ref(:class, i) { klass }
            Views::NestedCall.new(var: var, klass: klass_ref, method: name, depth: (", depth + 1" if @recursive && Compiler.recursive?(klass)),
                                  record: yield, item: item, guard: !trusted, dump: (dump_method if dump?(name)))
          end

          # The checks of one value, a scalar field or a list item, in the order they run: the exact
          # check (with the mode's coercion when it fails), text, finiteness, then each constraint. The
          # first failing check is the value's error. `record.(code, message)` gives the recorded
          # error's expression: the one difference between a field and a list item. `spec` is the IR
          # field or list item: its `constraints:` (final values) and `shown:`.
          # `key_coercer`: a map key's `[coercer, trusted]`, its own table entry (nil: no coercion).
          def value_checks(kind, spec, x, trusted, scope, record, key_coercer: nil)
            # Any: one copy, which fails only for a value nested deeper than max_depth.
            if kind == :any
              test = "MODEL_FROZEN::TOO_DEEP.equal?(#{x} = MODEL_FROZEN.copy(#{x}, #{Literal.emit(@config.max_depth)}))"
              return [Views::Check.new(test: test, record: record.(:depth_exceeded, depth_ctx), code: :depth_exceeded)]
            end

            constraints = spec[:constraints]
            emitter = Emitters::BY_KIND.fetch(kind)
            coercer = key_coercer ? key_coercer.first : Coerce.for(spec, @config.mode, trusted, casing: input_casing)
            check = format(trusted ? emitter.trusted_check : emitter.check, v: x)
            operand = if key_coercer then (ref(:key_coercer, kind, key_coercer.last) { coercer } if coercer)
                      # A Time or Date field's parser reads its own formats: one per position.
                      elsif spec[:format] || spec[:members] then (ref(:coercer, kind, *scope, :format) { coercer } if coercer)
                      elsif coercer then ref(:coercer, kind) { coercer }
                      end
            codes = Messages.type_codes(kind, !coercer.nil?)
            if codes.size == 1
              test = coercer ? "!#{check} && MODEL_INVALID.equal?(#{x} = #{operand}.coerce(#{x}))" : "!#{check}"
              checks = [Views::Check.new(test: test, record: record.(codes.first), code: codes.first)]
            else
              # Which type error depends on the value given, kept in `r<x>` (only on the coercion path).
              raw = "r#{x}"
              test = "!#{check} && MODEL_INVALID.equal?(#{x} = #{operand}.coerce(#{raw} = #{x}))"
              checks = [Views::Check.new(test: test, record: record.(:type, select: [kind, true, raw, spec[:format]]), code: :type)]
            end
            # Why text first: an exact String is checked before any other string check (a subclass or a
            # Symbol has just been copied into one, and JSON.parse passes broken UTF-8 through), so
            # lengths, patterns and `in:` never see broken bytes or UTF-16.
            if emitter.text
              checks << Views::Check.new(test: "!(#{x}.ascii_only? || MODEL_TEXT.valid?(#{x}))",
                                         record: record.(:string_unicode), code: :string_unicode)
            end
            # After any coercion: `10**400.to_f` and `Float("1e400")` are Infinity.
            checks << Views::Check.new(test: "!#{x}.finite?", record: record.(:finite_number), code: :finite_number) if emitter.finite
            Emitters::TESTS.each do |option, condition|
              next unless constraints.key?(option)

              stored = constraints.fetch(option)
              operand = Emitters.literal?(option, stored) ? Literal.emit(stored) : ref(:constraint, *scope, option) { stored }
              code, ctx = Messages.constraint(option, stored, spec[:shown].fetch(option))
              recorded = record.(code, ctx)
              if option == :pattern
                # A match past the Regexp's timeout is the value's error, never a raise: `m<i>` is nil
                # only then. A rescue clause, not the modifier, so nothing but the timeout is caught.
                # One test, so a matching value pays no second one.
                m = "m#{scope.drop(1).join('_')}"
                test = "!(#{m} = begin; #{format(condition, v: x, c: operand)}; rescue ::Regexp::TimeoutError; end)"
                recorded = "(#{m}.nil? ? #{record.(:pattern_timeout, Messages.timeout(stored))} : #{recorded})"
              else
                test = "!(#{format(condition, v: x, c: operand)})"
              end
              checks << Views::Check.new(test: test, record: recorded, code: code)
            end
            checks
          end

          def custom_validators(plan, path)
            i = plan.index
            validators = ref(:validators, i) { plan.validators }
            Views::CustomValidators.new(var: "v#{i}", errors_before: "b#{i}", guard: true, freeze: plan.emitter.freeze_copy, skip_nil: false, validators: validators,
                                        record: "MODEL_VALIDATORS.at(#{ref(:path, i) { path }}, v#{i})")
          end
        end
      end
    end
  end
end

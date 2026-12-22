# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Plain
        # A field that failed: one error node (prebuilt) or the nodes of a list's failing items.
        # Never a value: nothing outside this engine creates one, so no input value, default or
        # validator result can be mistaken for one.
        class Rejected
          # @param node [Error, Nested, nil]
          # @param nodes [Array, nil] owned by this object (a list's item nodes)
          def initialize(node, nodes = nil)
            @node = node
            @nodes = nodes
            freeze
          end

          def self.one(node) = new(node)
          def self.many(nodes) = new(nil, nodes)

          # Yields each error node (a list item's failure is put under the list and the index).
          def each_node(&)
            @nodes ? @nodes.each(&) : yield(@node)
          end

          # @param errors [Array, nil] the errors so far
          # @return [Array] `errors` with this failure's nodes appended (a list's own node Array
          #   becomes the errors Array when there is none yet)
          def into(errors)
            return (errors || []) << @node unless @nodes

            errors ? errors.concat(@nodes) : @nodes
          end
        end

        # One constraint of a value: the shared predicate ({Constraints::OPTIONS}), its stored
        # operand from the IR, and the prebuilt failure the value's check returns when it does not
        # hold. `holds?` is nil when a `pattern:` match raised `Regexp::TimeoutError`: the value
        # then fails with `timeout_failure` (`:pattern_timeout`) instead of raising.
        class Constraint
          attr_reader :failure, :timeout_failure

          def initialize(option, operand, failure, timeout_failure)
            @holds = Constraints::OPTIONS.fetch(option).holds
            @operand = operand
            @failure = failure
            @timeout_failure = timeout_failure
            freeze
          end

          # @return [Boolean, nil]
          def holds?(value)
            @holds.call(value, @operand)
          rescue ::Regexp::TimeoutError
            nil
          end
        end

        # The checks of one value, one module per shape of value: scalars, nested classes and lists.
        # Each `check(value, spec, depth)` returns the value (coerced in lax mode, checked) or the
        # spec's failure of the first check that fails, in the order every engine checks: the exact
        # type (with the mode's coercion when it fails), finiteness or text, then each constraint in
        # {Constraints::OPTIONS} order.
        module Checks
          # Scalar kind => its exact type check. An exact String: a subclass is coerced into a plain
          # copy (or rejected in strict mode).
          EXACT = {
            integer: ->(v) { ::Integer === v },
            float: ->(v) { ::Float === v },
            string: ->(v) { ::String === v && v.instance_of?(::String) },
            symbol: ->(v) { ::Symbol === v },
            boolean: ->(v) { true.equal?(v) || false.equal?(v) },
            time: ->(v) { Temporal.time?(v) },
            date: ->(v) { Temporal.date?(v) },
            any_of: ->(_) { false } # always through its {AnyOf::Reader}
          }.freeze

          module Scalar
            def self.check(value, spec, _depth)
              unless spec.exact.call(value)
                coerced = spec.coerce(value)
                return spec.type_failure(value) if INVALID.equal?(coerced)

                value = coerced
              end
              # After coercion too: `(10**400).to_f` and `Float("1e400")` are Infinity.
              return spec.failure(:finite_number) if spec.finite && !value.finite?
              # Before any length, pattern or `in:` sees the text.
              return spec.failure(:string_unicode) if spec.text && !(value.ascii_only? || Text.valid?(value))

              Checks.constrained(value, spec)
            end
          end

          # A nested class: an instance passes as it is; a failure is kept as one node under the
          # field. ({Checks.nested} written out: one Ruby frame less per level of nesting, so
          # max_depth 256 fits a Fiber's stack.)
          module Dto
            def self.check(value, spec, depth)
              return value if spec.klass === value

              result = spec.deeper ? spec.klass.__send__(spec.validator, value, depth + 1) : spec.klass.__send__(spec.validator, value)
              result.instance_of?(Failure) ? Rejected.one(Nested.new(spec.path, nil, result)) : result
            end
          end

          # The Array check and the size constraints (Array's own `size`) come first, on the value as
          # given; then an Array subclass is copied (in C) and the items are checked.
          module List
            def self.check(value, spec, depth)
              return spec.type_failure(value) unless ::Array === value

              sized = Checks.constrained(value, spec)
              return sized unless sized.equal?(value)

              list = value.instance_of?(::Array) ? value : ::Array.new(value)
              spec.item.klass ? Checks.dto_items(list, spec, depth) : Checks.items(list, spec, depth)
            end
          end

          # `Any`: no checks; the value is stored as a deeply frozen copy ({Frozen}), or fails only when
          # it is nested deeper than the class's `max_depth` (`spec.limit`).
          module Anything
            def self.check(value, spec, _depth)
              copy = Frozen.copy(value, spec.limit)
              Frozen::TOO_DEEP.equal?(copy) ? spec.failure(:depth_exceeded) : copy
            end
          end

          # A map: the Hash check and the entry-count constraints first, on the value as given; then
          # every entry, in input order, read with Hash's own methods ({Map.keys}, {Map.values}).
          module Map
            def self.check(value, spec, depth)
              return spec.type_failure(value) unless ::Hash === value

              sized = Checks.constrained(value, spec)
              sized.equal?(value) ? Checks.entries(value, spec, depth) : sized
            end
          end

          # The path of a list item's own errors: the enclosing list puts them under itself and the
          # index.
          EMPTY_PATH = [].freeze

          # Value kind => its check.
          BY_KIND = { integer: Scalar, float: Scalar, string: Scalar, symbol: Scalar, boolean: Scalar, time: Scalar, date: Scalar, any_of: Scalar,
                      any: Anything, dto: Dto, list: List, map: Map }.freeze

          class << self
            # @return [Object] `value`, or the failure of the first constraint it breaks
            #   (`while` loops here: `return` from inside a block allocates)
            def constrained(value, spec)
              constraints = spec.constraints
              i = 0
              while i < constraints.size
                constraint = constraints[i]
                unless (held = constraint.holds?(value))
                  return held.nil? ? constraint.timeout_failure : constraint.failure
                end

                i += 1
              end
              value
            end

            # @return [InstanceMethods, Failure] the nested class's result; the depth goes on only
            #   between two classes of one recursive cycle (the contract: only a recursive class's
            #   methods take it)
            def nested(value, spec, depth)
              return value if spec.klass === value

              spec.deeper ? spec.klass.__send__(spec.validator, value, depth + 1) : spec.klass.__send__(spec.validator, value)
            end

            # Scalar items, or lists (a list of lists): the caller's frozen Array is kept when no
            # item changed; otherwise a copy holds the changed items (coerced, transformed by an item
            # validator, an inner list's own copy) and frozen copies of mutable strings. Every item is
            # checked: an item's failure is an Error, or a Rejected holding an inner list's nodes.
            def items(list, spec, depth)
              item_spec = spec.item
              checker = item_spec.checker
              # An Any item: nil is a value like any other (item validators see it), and the copy is
              # stored as it is (a kept object is never `dup`ed).
              any = checker.equal?(Anything)
              out = nodes = nil
              i = 0
              while i < list.size
                item = list[i]
                # A nil item of a nullable type passes: no checks, no item validators. (`nil.equal?`:
                # never a method of the value.)
                if item_spec.nullable && !any && nil.equal?(item)
                  value = nil
                else
                  value = checker.check(item, item_spec, depth)
                  # An `Any` keeps any object as it is, an Error given as a value too: that is no failure.
                  kept = any && value.equal?(item)
                  value = validated(value, item_spec, EMPTY_PATH, kept)
                  kept &&= value.equal?(item)
                end
                if kept then nil
                elsif value.instance_of?(Error) then (nodes ||= []) << Nested.new(spec.path, i, value)
                elsif value.instance_of?(Rejected) then value.each_node { |node| (nodes ||= []) << Nested.new(spec.path, i, node) }
                elsif any then (out ||= list.dup)[i] = value unless value.equal?(item)
                elsif !value.equal?(item) || !value.frozen? then (out ||= list.dup)[i] = value.frozen? ? value : Frozen.copy(value)
                end
                i += 1
              end
              return Rejected.many(nodes) if nodes

              out ? out.freeze : (list.frozen? ? list : list.dup.freeze)
            end

            # An item's validators (`validate:` in `List[...]`, `Map[...]` or `Key[...]`), on an item that
            # passed its checks: its value (transformed, or kept), or the validator's error as an item
            # Error (`path`: `[]`, or a key's `[:"[key]"]`). A String is frozen first, so a validator
            # never sees the caller's mutable object.
            # @param kept [Boolean] whether the value is the object an `Any` was given (an Error given as a
            #   value is one, and its validators see it)
            def validated(value, item_spec, path = EMPTY_PATH, kept = false)
              return value if !item_spec.validators || (!kept && (value.instance_of?(Error) || value.instance_of?(Rejected)))

              value = Fields.frozen_text(value)
              result = Validators.run(item_spec.owner, item_spec.validators, value)
              CustomError === result ? Validators.at(path, result) : result
            end

            # A map's entries, in input order, into a new frozen Hash (the input itself when it is a frozen
            # plain Hash and no key or value changed). Per entry: the key's checks, its validators, the
            # duplicate check (keys that are the same once converted), then the value's checks and, when
            # the entry has no error, its validators. Errors are put under the map and the key as given.
            def entries(map, spec, depth)
              key_spec = spec.map_key
              value_spec = spec.item
              any = value_spec.checker.equal?(Anything)
              keys = Model::Map.keys(map)
              values = Model::Map.values(map)
              out = {}
              changed = !Model::Map.reusable?(map)
              nodes = nil
              i = 0
              while i < keys.size
                given = keys[i]
                at = nil
                clean = true
                key = validated(key_spec.checker.check(spec.read_key ? Casing.read_key(given) : given, key_spec, depth), key_spec, Model::Map::KEY_PATH)
                if key.instance_of?(Error)
                  (nodes ||= []) << Nested.new(spec.path, at ||= Model::Map.at(given), key)
                  clean = false
                elsif out.key?(key)
                  (nodes ||= []) << Nested.new(spec.path, at ||= Model::Map.at(given), key_spec.failure(:duplicate_key))
                  clean = false
                end
                raw = values[i]
                value = value_spec.nullable && !any && nil.equal?(raw) ? nil : value_spec.checker.check(raw, value_spec, depth)
                # An `Any` keeps any object as it is, an Error given as a value too: that is no failure.
                kept = any && value.equal?(raw)
                if !kept && value.instance_of?(Error) then (nodes ||= []) << Nested.new(spec.path, at ||= Model::Map.at(given), value)
                elsif !kept && value.instance_of?(Rejected) then value.each_node { |node| (nodes ||= []) << Nested.new(spec.path, at ||= Model::Map.at(given), node) }
                elsif clean && !(value_spec.nullable && !any && nil.equal?(value))
                  value = validated(value, value_spec, EMPTY_PATH, kept)
                  (nodes ||= []) << Nested.new(spec.path, at ||= Model::Map.at(given), value) if value.instance_of?(Error) && !(kept && value.equal?(raw))
                end
                value = Fields.frozen_text(value)
                changed = true unless key.equal?(given) && value.equal?(raw)
                # Every key goes in, a failed one too: only a key with no error of its own is checked
                # for a duplicate, whatever other entries recorded.
                out[key] = value
                i += 1
              end
              return Rejected.many(nodes) if nodes

              changed ? out.freeze : map
            end

            # Items of a nested class, each through its class (then its item validators), into a new
            # frozen Array.
            def dto_items(list, spec, depth)
              out = ::Array.new(list.size)
              nodes = nil
              i = 0
              while i < list.size
                value = list[i]
                unless spec.item.nullable && nil.equal?(value)
                  value = nested(value, spec.item, depth)
                  value = validated(value, spec.item) unless value.instance_of?(Failure)
                end
                (nodes ||= []) << Nested.new(spec.path, i, value) if value.instance_of?(Failure) || value.instance_of?(Error)
                out[i] = value
                i += 1
              end
              nodes ? Rejected.many(nodes) : out.freeze
            end
          end
        end
      end
    end
  end
end

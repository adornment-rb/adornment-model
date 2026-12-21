# frozen_string_literal: true

module Adornment
  module Model
    # The compiled schema of a DTO class: plain frozen data, the only input of an engine (see
    # {Engine}); engines read nothing else. It holds what the declaration means, nothing about
    # how Ruby code checks it (no templates, table slots, coercer modules or emitter records).
    # docs/ir.md documents every key.
    #
    #   {
    #     version: 8,                                      # {VERSION}
    #     name: "User",                                    # Module#name, or nil
    #     config: { mode: :lax, extra: :forbid, keys: :string, max_depth: 64, pattern_timeout: nil, frozen: true },
    #     recursive: false,                                # part of a cycle of nested classes
    #     fields: [
    #       { name: :id, required: true,
    #         type: { kind: :integer, nullable: false, constraints: { gt: 0 }, shown: { gt: "0" }, validators: [] } },
    #       { name: :tags, required: false, default: [],
    #         type: { kind: :list, constraints: { max_items: 3 }, shown: { max_items: "3" }, validators: [],
    #                 item: { kind: :string, constraints: { min_length: 1 }, shown: { min_length: "1" },
    #                         validators: [:normalized] } } },
    #       { name: :address, required: true,
    #         type: { kind: :dto, class: Address, constraints: {}, shown: {}, validators: [] } }
    #     ],
    #     features: [:defaults, :forbid, :item_validators, :lax, :lists, :nested]
    #   }
    #
    # - A type node is `{ kind:, nullable:, constraints:, shown:, validators: }` (`nullable`: the
    #   type is `Optional[...]` or `Any`, nil passes), with `class:` for a nested class (`:dto`)
    #   and `item:` (the item's node) for a list. Kinds: `:integer`, `:float`, `:string`,
    #   `:symbol`, `:boolean`, `:time`, `:date` (with `format:`, the frozen list of formats its
    #   text may have, see {Temporal}), `:any` (no checks, no constraints), `:dto`, `:list`, `:map`
    #   (with `key:` and `value:` nodes).
    # - `constraints:` are final values ({Constraints.store}): engines use them as they are.
    #   Numerics as declared; a `pattern:` Regexp frozen, with the class's `pattern_timeout:` when
    #   it can backtrack and has no timeout of its own; `in:` a frozen Set of frozen members.
    #   `shown:` has each constraint as messages show it ({Constraints.show}).
    # - A node's `validators:` are the `validate:` methods of its position in `List[...]`, run on
    #   each item at that level; a field's root node has none. A field with custom validators
    #   (`Validates`) has `validators:`, the method names in the order they run.
    # - `key:` is the field's name outside Ruby, present only when it differs from `name:` ({IR.key}).
    # - An `AnyOf` node (`:any_of`) has `members:`, a strict {TypeAdapter} per type.
    # - `required:` is true unless the field has `default:` (a frozen literal, nil included) or
    #   `default_factory:` (a Proc), present only when declared; and `location:` ("path:line" of its `Field(...)`) when it is known (the same
    #   String object for every class that inherits the field).
    # - Inheritance: `fields` are the root ancestor's, in their order, then each subclass's. A
    #   subclass's `Field` for an inherited name replaces that field entirely, in its place; new
    #   names follow. `config` is the parent's with the subclass's `Adornment::Model[...]` keys
    #   merged over it.
    # @api private
    module IR
      # The shape of the IR; an engine that reads another shape refuses it.
      VERSION = 8

      # Feature => whether a field uses it (`features:`, what an engine must support, see
      # {Engine}), at any level of its type. Integer, Float, String and Boolean values, the
      # number, length and `in:` constraints, both key styles, `validate_json` and `to_h` are not
      # features: every engine implements them.
      FIELD_FEATURES = {
        symbol: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :symbol } },
        # Time and Date values, at any level, with their formats ({Temporal}).
        temporal: ->(field) { nodes(field[:type]).any? { |node| Temporal::KINDS.include?(node[:kind]) } },
        any: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :any } },
        nullable: ->(field) { field[:type][:nullable] },
        nullable_items: ->(field) { nodes(field[:type]).drop(1).any? { |node| node[:nullable] } },
        # A literal default other than nil (`default: nil` on a nullable type is what `:nullable` covers).
        defaults: ->(field) { field.key?(:default) && !field[:default].nil? },
        default_factory: ->(field) { field.key?(:default_factory) },
        nested: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :dto } },
        lists: ->(field) { field[:type][:kind] == :list },
        nested_lists: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :list && node[:item][:kind] == :list } },
        pattern: ->(field) { nodes(field[:type]).any? { |node| node[:constraints].key?(:pattern) } },
        custom_validators: ->(field) { field.key?(:validators) },
        # `validate:` of list items and map values (a map key's are `:map_key_constraints`).
        item_validators: ->(field) { nodes(field[:type], keys: false).any? { |node| !node[:validators].empty? } },
        maps: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :map } },
        # A field written under another name outside Ruby (`key:`).
        renamed: ->(field) { field.key?(:key) },
        # `default: Unset`.
        unset: ->(field) { Unset.equal?(field[:default]) },
        any_of: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :any_of } },
        # `Key[T, ...]` with constraints or `validate:`.
        map_key_constraints: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :map && (!node[:key][:constraints].empty? || !node[:key][:validators].empty?) } }
      }.freeze
      # Feature => whether the class as a whole uses it.
      CLASS_FEATURES = {
        recursive: ->(ir) { ir[:recursive] },
        lax: ->(ir) { ir[:config][:mode] == :lax },
        forbid: ->(ir) { ir[:config][:extra] == :forbid }
      }.freeze
      # Every feature, sorted.
      FEATURES = (FIELD_FEATURES.keys + CLASS_FEATURES.keys).sort.freeze

      MODULE_NAME = Module.instance_method(:name)
      # Declarations already warned about ({.warn_unbounded}), by the identity of their location
      # String: a subclass compiling an inherited field shares it, a new declaration on the same
      # line (a loop) does not.
      WARNED = ObjectSpace::WeakMap.new
      private_constant :MODULE_NAME, :WARNED

      class << self
        # @param klass [Class] a Model class
        # @param warn [Boolean] whether to warn about unbounded patterns (compilation does; a look
        #   at the IR before it, such as the conformance suite's feature check, does not)
        # @return [Hash] the class's IR, deep-frozen
        # @raise [DefinitionError] for a field name that is not an identifier
        def build(klass, warn: true)
          config = klass.model_config
          ir = { version: VERSION, name: MODULE_NAME.bind_call(klass), config: config.to_h.except(:engine),
                 recursive: recursive?(klass), fields: fields(klass, config.pattern_timeout) }
          ir[:features] = features(ir)
          ir = Frozen.copy(ir)
          warn_unbounded(ir) if warn
          ir
        end

        # @param ir [Hash] an IR without `features:` yet
        # @return [Array<Symbol>] the features it uses, sorted
        def features(ir)
          used = FIELD_FEATURES.select { |_, uses| ir[:fields].any?(&uses) }.keys
          used.concat(CLASS_FEATURES.select { |_, uses| uses.call(ir) }.keys)
          used.sort
        end

        # @param field [Hash] an IR field
        # @return [String] its name outside Ruby: in String-keyed input, JSON and JSON Schema
        def key(field) = field[:key] || field[:name].name

        # @param field [Hash] an IR field
        # @return [Symbol] its element of an error path: {.key} as a Symbol
        def step(field) = field.key?(:key) ? field[:key].to_sym : field[:name]

        # @param ir [Hash]
        # @return [Array<Class>] the Model classes its fields nest, at any level of their types
        def nested(ir) = ir[:fields].flat_map { |field| nodes(field[:type]).filter_map { |node| node[:class] } }.uniq

        # @param node [Hash] a type node (an IR one, or {Field#node})
        # @param keys [Boolean] whether to include map keys' nodes
        # @return [Array<Hash>] the node and the nodes of its items, map keys and map values,
        #   outermost first
        def nodes(node, keys: true)
          case node[:kind]
          when :list then [node, *nodes(node[:item], keys: keys)]
          when :map then [node, *(nodes(node[:key]) if keys), *nodes(node[:value], keys: keys)]
          else [node]
          end
        end

        # Whether `klass` can reach itself through the types of its nested fields (a class nested
        # in itself, or A -> B -> A).
        # @param klass [Class]
        # @return [Boolean]
        def recursive?(klass)
          seen = {}.compare_by_identity
          stack = nested_classes(klass)
          until stack.empty?
            type = stack.pop
            return true if type.equal?(klass)
            next if seen[type]

            seen[type] = true
            stack.concat(nested_classes(type))
          end
          false
        end

        # @param klass [Class] a Model class
        # @return [Array<Class>] the Model classes from the root ancestor down to `klass`
        def lineage(klass) = klass.ancestors.select { |a| ::Class === a && a < InstanceMethods }.reverse

        # @param klass [Class] a Model class
        # @return [Hash{Symbol => Array(Class, Field)}] every field `klass` has (inherited ones
        #   first, in their places), with the class that declared it; a {TypeAdapter}'s class has
        #   the Field it was given
        def declared(klass)
          given = klass.instance_variable_get(:@__model_given)
          return given.transform_values { |field| [klass, field] } if given

          merged = {}
          lineage(klass).each do |owner|
            owner.own_annotated_methods.each do |name|
              field = owner.own_annotations_for(name, Field).first
              merged[name] = [owner, field] if field # an existing key keeps its position
            end
          end
          merged
        end

        private

        # A {Field#node} (declared values) as an IR node (final values).
        def node(declared, pattern_timeout)
          constraints = declared[:constraints]
          out = { kind: declared[:kind], nullable: declared[:nullable],
                  constraints: constraints.to_h { |option, value| [option, Constraints.store(option, value, pattern_timeout)] },
                  shown: constraints.to_h { |option, value| [option, Constraints.show(option, value)] },
                  validators: declared[:validators] }
          out[:class] = declared[:class] if declared.key?(:class)
          out[:format] = declared[:format] if declared.key?(:format)
          out[:members] = declared[:members].map { |type| TypeAdapter.new(type, mode: :strict) } if declared.key?(:members)
          out[:item] = node(declared[:item], pattern_timeout) if declared.key?(:item)
          out[:key] = node(declared[:key], pattern_timeout) if declared.key?(:key)
          out[:value] = node(declared[:value], pattern_timeout) if declared.key?(:value)
          out
        end

        # Warns, once per declaration and pointing at its `Field(...)` line, that a field's pattern
        # can backtrack with no time limit, and how to bound it.
        def warn_unbounded(ir)
          ir[:fields].each do |field|
            depth = nodes(field[:type]).index { |node| (regexp = node[:constraints][:pattern]) && Constraints.unbounded?(regexp) }
            next unless depth

            regexp = nodes(field[:type])[depth][:constraints][:pattern]
            location = field[:location]
            next if location && WARNED.key?(location)

            WARNED[location] = true if location
            what = "#{ir[:name] || 'anonymous DTO class'}##{field[:name]}#{' (each item)' * depth}"
            warn("#{"#{location}: " if location}warning: #{what}: pattern #{regexp.inspect} can backtrack catastrophically " \
                 "and has no timeout. Bound it with Regexp.new(source, timeout: seconds), " \
                 "Adornment::Model[pattern_timeout: seconds], or Regexp.timeout set before DTO classes compile.")
          end
        end

        # The Model classes a class's fields nest, at any level of their types.
        def nested_classes(klass) = declared(klass).values.flat_map { |_, field| nodes(field.node).filter_map { |node| node[:class] } }

        # @param klass [Class] a Model class
        # @return [Hash{Symbol => Array<Symbol>}] validator method name => the fields it validates:
        #   the nearest `Validates` on each method along the lineage (root's methods first)
        def validators(klass)
          by_method = {}
          lineage(klass).each do |owner|
            owner.own_annotated_methods(singleton: true).each do |name|
              found = owner.own_annotations_for(name, Validates, singleton: true)
              by_method[name] = found.flat_map(&:fields).uniq unless found.empty?
            end
          end
          by_method
        end

        def fields(klass, pattern_timeout)
          list = field_entries(klass, pattern_timeout)
          check_keys!(klass, list)
          by_field = Hash.new { |hash, key| hash[key] = [] }
          label = MODULE_NAME.bind_call(klass) || "anonymous DTO class"
          validators(klass).each do |method, names|
            check_validator!(klass, method, label)
            names.each do |field|
              raise DefinitionError, "#{label}: Validates(:#{field}) above #{method}: #{label} has no field #{field}" unless list.any? { |entry| entry[:name] == field }

              by_field[field] << method
            end
          end
          list.each do |entry|
            nodes(entry[:type]).each { |node| node[:validators].each { |method| check_validator!(klass, method, label, entry[:name]) } }
            entry[:validators] = by_field[entry[:name]] if by_field.key?(entry[:name])
          end
        end

        # A validator method (`Validates`, or `validate:` of a field's items) must be a singleton
        # method of the class taking the value as its one argument.
        def check_validator!(klass, method, label, item_of = nil)
          singleton = klass.singleton_class
          unless singleton.method_defined?(method) || singleton.private_method_defined?(method)
            what = item_of ? "the item validator #{method} of #{item_of} (validate: :#{method})" : "the validator #{method}"
            raise DefinitionError, "#{label}: #{what} is #{item_of ? 'not' : 'declared but no longer'} defined" \
                                   "#{" (write def self.#{method}(item) in #{label})" if item_of}"
          end

          Validators.check_arity!(singleton.instance_method(method), "#{label}.#{method}")
        end

        def field_entries(klass, pattern_timeout)
          declared(klass).map do |name, (owner, field)|
            raise DefinitionError, "field name #{name.inspect} is not an identifier" unless Attach::NAME.match?(name)

            check_reader!(klass, name, owner, field) unless owner.equal?(klass)

            entry = { name: name, type: node(field.node, pattern_timeout), required: field.required? }
            entry[field.factory? ? :default_factory : :default] = field.default if field.default?
            key = field.key
            entry[:key] = key.freeze if key && key != name.name
            location = Field.location(owner, name)
            entry[:location] = location if location
            entry
          end
        end

        # Two fields read from one name would both get its value.
        def check_keys!(klass, list)
          list.group_by { |entry| key(entry) }.each do |key, same|
            next if same.size == 1

            raise DefinitionError, "#{MODULE_NAME.bind_call(klass) || 'anonymous DTO class'}: fields #{same.map { |entry| entry[:name] }.join(', ')} " \
                                   "are all written #{key.inspect}"
          end
        end

        # An inherited field's reader must still be the one its `Field` annotates: a subclass
        # redefines a field only with `Field(...)` + `attr_reader`, and cannot remove one.
        def check_reader!(klass, name, owner, field)
          label = MODULE_NAME.bind_call(klass) || "anonymous DTO class"
          unless klass.public_method_defined?(name)
            raise DefinitionError, "#{label}: the inherited field #{name} (declared in #{MODULE_NAME.bind_call(owner) || owner.inspect}) " \
                                   "has no public reader; removing an inherited field is not supported"
          end
          return if klass.annotations_for(name, Field).first.equal?(field)

          by = klass.instance_method(name).owner
          raise DefinitionError, "#{label}: the inherited field #{name} (declared in #{MODULE_NAME.bind_call(owner) || owner.inspect}) " \
                                 "has a reader without a Field in #{MODULE_NAME.bind_call(by) || by.inspect}; " \
                                 "redeclare it with Field(...) above attr_reader :#{name}"
        end
      end
    end
  end
end

# frozen_string_literal: true

module Adornment
  module Model
    # The compiled schema of a DTO class: plain frozen data, the only input of an engine (see
    # {Engine}); engines read nothing else. It holds what the declaration means, nothing about
    # how Ruby code checks it (no code, table slots or coercer modules).
    # docs/ir.md documents every key.
    #
    # This file has the schema's shape and how to read it; {Schema::Builder} makes it from a class, and
    # schema/features.rb lists what an engine must support.
    #
    #   {
    #     version: 9,                                      # {VERSION}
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
    # - An `AnyOf` node (`:any_of`) has `members:`, the node of each type; {AnyOf::Reader} reads them.
    # - `required:` is true unless the field has `default:` (a frozen literal, nil included) or
    #   `default_factory:` (a Proc), present only when declared; and `location:` ("path:line" of its `Field(...)`) when it is known (the same
    #   String object for every class that inherits the field).
    # - `title:`, `description:`, `examples:` and `deprecated:` of a field, and the class's `description:`, are
    #   for the JSON Schema ({Schema::Documentation}), present only when declared. Engines pass over them.
    # - Inheritance: `fields` are the root ancestor's, in their order, then each subclass's. A
    #   subclass's `Field` for an inherited name replaces that field entirely, in its place; new
    #   names follow. `config` is the parent's with the subclass's `Adornment::Model[...]` keys
    #   merged over it.
    # @api private
    module IR
      # The shape of the IR; an engine that reads another shape refuses it.
      VERSION = 9

      class << self
        # @param klass [Class] a Model class
        # @param warn [Boolean] whether to warn about unbounded patterns (compilation does; a look
        #   at the IR before it, such as the conformance suite's feature check, does not)
        # @return [Hash] the class's IR, deep-frozen
        # @raise [DefinitionError] for a declaration that cannot compile
        def build(klass, warn: true) = Schema::Builder.new(klass).build(warn: warn)

        # @param field [Hash] an IR field
        # @return [String] its name outside Ruby: in String-keyed input, JSON and JSON Schema
        def key(field) = field[:key] || field[:name].name

        # @param field [Hash] an IR field
        # @return [Symbol] its element of an error path: {.key} as a Symbol
        def step(field) = field.key?(:key) ? field[:key].to_sym : field[:name]

        # @param ir [Hash]
        # @param members [Boolean] whether to include the classes inside an `AnyOf`
        # @return [Array<Class>] the Model classes its fields nest, at any level of their types
        def nested(ir, members: false) = ir[:fields].flat_map { |field| classes(field[:type], members: members) }.uniq

        # @param node [Hash] a type node
        # @return [Array<Class>] the Model classes in it, at any level (see {.nested})
        def classes(node, members: false) = nodes(node, members: members).filter_map { |each| each[:class] }.uniq

        # @param node [Hash] a type node (an IR one, or {Field#node})
        # @param keys [Boolean] whether to include map keys' nodes
        # @param members [Boolean] whether to include an `AnyOf`'s members, which its
        #   {AnyOf::Reader} reads and not the engine
        # @return [Array<Hash>] the node and the nodes inside it, outermost first
        def nodes(node, keys: true, members: false)
          [node, *inner(node, keys: keys, members: members).flat_map { |each| nodes(each, keys: keys, members: members) }]
        end

        # @return [Array<Hash>] the nodes directly inside a node: a list's item, a map's key and
        #   value, an `AnyOf`'s members (see {.nodes} for `keys:` and `members:`)
        def inner(node, keys: true, members: false)
          case node[:kind]
          when :list then [node[:item]]
          when :map then keys ? [node[:key], node[:value]] : [node[:value]]
          when :any_of then members ? node[:members] : []
          else []
          end
        end

        # Whether `klass` can reach itself through the types of its nested fields (a class nested
        # in itself, or A -> B -> A).
        # @param klass [Class]
        # @param members [Boolean] whether a way through an `AnyOf`'s members counts. The engines count
        #   the depth of the ways that do not; {AnyOf::Reader} counts its own.
        # @return [Boolean]
        def recursive?(klass, members: false) = reached(klass, members: members).any? { |type| type.equal?(klass) }

        # @param klass [Class]
        # @param members [Boolean] as for {.recursive?}
        # @return [Array<Class>] the classes nested in its fields, at any depth
        def reached(klass, members: false)
          seen = {}.compare_by_identity
          stack = nested_classes(klass, members)
          until stack.empty?
            type = stack.pop
            next if seen[type]

            seen[type] = true
            stack.concat(nested_classes(type, members))
          end
          seen.keys
        end

        # @param klass [Class] a Model class
        # @return [Array<Class>] the Model classes from the root ancestor down to `klass`
        def lineage(klass) = klass.ancestors.select { |a| ::Class === a && a < InstanceMethods }.reverse

        # @param klass [Class] a Model class
        # @return [Hash{Symbol => Array(Class, Field)}] every field `klass` has (inherited ones
        #   first, in their places), with the class that declared it
        def declared(klass)
          merged = {}
          lineage(klass).each do |owner|
            owner.own_annotated_methods.each do |name|
              field = owner.own_annotations_for(name, Field).first
              merged[name] = [owner, field] if field # an existing key keeps its position
            end
          end
          merged
        end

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

        private

        # The Model classes a class's fields nest, at any level of their types.
        def nested_classes(klass, members = false) = declared(klass).values.flat_map { |_, field| classes(field.node, members: members) }
      end
    end
  end
end

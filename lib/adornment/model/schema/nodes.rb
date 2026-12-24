# frozen_string_literal: true

module Adornment
  module Model
    module Schema
      # A type as written (`List[Integer, gt: 0]`) as a tree of nodes, one per type in it, each
      # checked with the keywords that constrain it ({Keywords}). A node is `{ kind:, type:,
      # nullable:, constraints:, validators: }`, with `class:` for a nested class, `format:` for a
      # Time or Date, `item:` for a list, `key:` and `value:` for a map, and `members:` for an
      # `AnyOf`. {.build} gives the values as declared, {.finish} the final ones, as the {IR} has them.
      # @api private
      module Nodes
        NO_VALIDATORS = [].freeze
        MODULE_NAME = Module.instance_method(:name)
        # A member's node also answers `node`, as the {TypeAdapter} it was up to IR 8 did:
        # adornment-api 0.1 calls it. Goes when adornment-api reads the nodes themselves.
        module Member
          def node = self
        end
        private_constant :NO_VALIDATORS, :MODULE_NAME, :Member

        class << self
          # @param type [Object] as written
          # @param constraints [Hash] the keywords to its right
          # @param validators [Array<Symbol>] the `validate:` methods of its position
          # @return [Hash] its node
          # @raise [DefinitionError]
          def build(type, constraints, validators = NO_VALIDATORS)
            case type
            when Optional::Type then optional(type, constraints, validators)
            when List::Type then list(type, constraints, validators)
            when Map::Type then map(type, constraints, validators)
            when AnyOf::Type then any_of(type, constraints, validators)
            when Key::Type then raise DefinitionError, "#{type.inspect} goes only in Map's key position: Map[#{type.inspect}, ...]"
            else single(type, constraints, validators)
            end
          end

          # @param declared [Hash] a node of {.build}
          # @param pattern_timeout [Numeric, nil] for the patterns that need one ({Config})
          # @return [Hash] it as an {IR} type node, with final values
          def finish(declared, pattern_timeout)
            constraints = declared[:constraints]
            out = { kind: declared[:kind], nullable: declared[:nullable],
                    constraints: constraints.to_h { |option, value| [option, Constraints.store(option, value, pattern_timeout)] },
                    shown: constraints.to_h { |option, value| [option, Constraints.show(option, value)] },
                    validators: declared[:validators] }
            out[:class] = declared[:class] if declared.key?(:class)
            out[:format] = declared[:format] if declared.key?(:format)
            out[:members] = declared[:members].map { |each| finish_member(each, pattern_timeout) } if declared.key?(:members)
            %i[item key value].each { |inner| out[inner] = finish(declared[inner], pattern_timeout) if declared.key?(inner) }
            out
          end

          private

          # Frozen here, in place: {Frozen.copy} would copy a node that is not into one without {Member}.
          def finish_member(declared, pattern_timeout) = Ractor.make_shareable(finish(declared, pattern_timeout).extend(Member))

          def node(kind, type, constraints, validators, **more)
            { kind: kind, type: type, nullable: false, constraints: constraints, validators: validators, **more }
          end

          # A scalar, `Any` or a model class.
          def single(type, constraints, validators)
            kind = kind(type)
            case kind
            when :any
              unless constraints.empty?
                unknown = constraints.keys.filter_map { |option| Keywords.unknown(option) }.first
                raise DefinitionError, unknown || "Any has no constraints, got #{constraints.keys.map { |option| "#{option}:" }.join(', ')}"
              end

              return node(kind, type, constraints, validators).merge(nullable: true) # nil is a value like any other
            when :dto then more = { class: type }
            when *Temporal::KINDS
              more = { format: Temporal.formats(kind, constraints[:format]) }
              constraints = constraints.except(:format)
            else more = {}
            end
            constraints.each { |option, value| Keywords.check(type, kind, option, value) }
            node(kind, type, constraints, validators, **more)
          end

          # `Optional[T]`: T's node, nullable. Transparent to keywords: they constrain T.
          def optional(type, constraints, validators)
            raise DefinitionError, "Optional needs one type: Optional[String]" if type.item.equal?(Optional::NONE)
            unless type.extra.empty?
              raise DefinitionError, "Optional takes one type, got #{[type.item, *type.extra].map(&:inspect).join(', ')}"
            end
            unless type.options.empty?
              raise DefinitionError, "#{type.inspect}: Optional takes no keywords; they belong to the enclosing position " \
                                     "(Field Optional[String], min_length: 1 or List[Optional[String], min_length: 1])"
            end
            raise DefinitionError, "#{type.inspect}: Optional[Optional[...]] is redundant" if type.item.is_a?(Optional::Type)
            raise DefinitionError, "#{type.inspect} is redundant: Any already accepts nil" if type.item.equal?(Any)

            build(type.item, constraints, validators).merge(nullable: true, type: type)
          end

          # `List[T, **item_constraints]`: the keywords constrain T (`validate:` its items); the
          # list's own `min_items:` / `max_items:` come from where it is used.
          def list(type, constraints, validators)
            raise DefinitionError, "List needs one item type: List[String]" if type.item.equal?(List::NONE)
            unless type.extra.empty?
              raise DefinitionError, "List takes one item type, got #{[type.item, *type.extra].map(&:inspect).join(', ')}"
            end

            raise DefinitionError, "#{type.inspect}: default: belongs to Field" if type.options.key?(:default)
            raise DefinitionError, "#{type.inspect}: optional: is gone: write List[Optional[T]] for items that may be nil" if type.options.key?(:optional)

            item = inside(type, type.item)
            Keywords.check_container(type, :list, item, constraints)
            node(:list, type, constraints, validators, item: item)
          end

          # `Map[K, V, **value_constraints]`: the keywords constrain V (`validate:` its values); the
          # map's own `min_entries:` / `max_entries:` come from where it is used.
          def map(type, constraints, validators)
            if type.key.equal?(Map::NONE) || type.value.equal?(Map::NONE)
              raise DefinitionError, "Map needs a key type and a value type: Map[String, Integer]"
            end
            unless type.extra.empty?
              raise DefinitionError, "Map takes a key type and a value type, got #{[type.key, type.value, *type.extra].map(&:inspect).join(', ')}"
            end

            raise DefinitionError, "#{type.inspect}: default: belongs to Field" if type.options.key?(:default)

            key = key(type.key)
            value = inside(type, type.value)
            Keywords.check_container(type, :map, value, constraints)
            node(:map, type, constraints, validators, key: key, value: value)
          end

          # A map's key: String, Symbol or Integer, never nil; `Key[T, **constraints]` constrains it
          # (`validate:` its keys).
          def key(type)
            written = type
            if type.is_a?(Key::Type)
              raise DefinitionError, "Key needs one type: Key[String]" if type.item.equal?(Key::NONE)
              raise DefinitionError, "Key takes one type, got #{[type.item, *type.extra].map(&:inspect).join(', ')}" unless type.extra.empty?

              type = type.item
            end
            raise DefinitionError, "Map keys are never nil: #{written.inspect} cannot take Optional[...]" if type.is_a?(Optional::Type)
            unless type.is_a?(Module) && %i[string symbol integer].include?(Constraints::SCALARS[type])
              raise DefinitionError, "Map keys must be String, Symbol or Integer, got #{type.inspect}"
            end

            written.is_a?(Key::Type) ? inside(written, type) : build(type, {})
          end

          # `AnyOf[String, Integer]`: each member is a type of its own, without keywords.
          def any_of(type, constraints, validators)
            raise DefinitionError, "AnyOf needs at least two types: AnyOf[String, Integer]" if type.members.size < 2
            raise DefinitionError, "#{type.inspect} takes no keywords; `in:` goes on the Field" unless type.options.empty?

            members = type.members.map { |member| member(type, member) }
            constraints.each { |option, value| Keywords.check(type, :any_of, option, value) }
            node(:any_of, type, constraints, validators, members: members)
          end

          def member(type, member)
            if member.is_a?(Optional::Type) || member.is_a?(AnyOf::Type) || member.equal?(Any)
              raise DefinitionError, "#{type.inspect}: #{member.inspect} cannot be a member; write Optional[AnyOf[...]] for nil"
            end

            node = build(member, {})
            # A member is read on its own ({AnyOf::Reader}), without the class that has the method.
            if IR.nodes(node, members: true).any? { |each| !each[:validators].empty? }
              raise DefinitionError, "#{type.inspect}: validate: does not work inside an AnyOf; write Validates(:name) above a validator method"
            end

            node
          end

          # The node of the type inside a `List[...]`, `Map[...]` or `Key[...]`, whose keywords are its.
          def inside(container, type)
            options = container.options
            described = options.keys & Documentation::KEYWORDS
            raise DefinitionError, "#{container.inspect}: #{described.first}: belongs to Field" unless described.empty?

            validators = options.key?(:validate) ? validator_names(container, options[:validate]) : NO_VALIDATORS
            build(type, options.except(:validate), validators)
          end

          def validator_names(type, value)
            names = value.is_a?(Array) ? value : [value]
            unless !names.empty? && names.all?(Symbol)
              raise DefinitionError, "#{type.inspect}: validate: takes a method name or a list of them, got #{value.inspect}"
            end

            names.uniq.freeze
          end

          # @return [Symbol] the kind of a scalar, `Any` or a model class (see {Constraints::KINDS})
          # @raise [DefinitionError] for anything else
          def kind(type)
            return :dto if type.is_a?(Class) && type < InstanceMethods
            raise DefinitionError, "#{type.inspect} is not a type#{instead(type)}" unless type.is_a?(Module)

            Constraints::SCALARS.fetch(type) { raise DefinitionError, unsupported(type) }
          end

          # What to write for an object that is not a type.
          def instead(value)
            case value
            when Array then ": write a list as List[#{value.map(&:inspect).join(', ')}]"
            # `Hash[String, Integer]` is Ruby's Hash.[], which built `{String => Integer}`.
            when Hash then ": write a map as Map[K, V] (Hash[...] builds a Hash)"
            else
              "; write Adornment::Model::List[...], Adornment::Model::Optional[...], " \
              "Adornment::Model::Map[...] or Adornment::Model::Any (a constant of that name in this namespace shadows it)"
            end
          end

          # Why a class or module is not a field type: often one that hides a type of the same name.
          def unsupported(type)
            short = MODULE_NAME.bind_call(type)&.split("::")&.last
            case short
            when "Any"
              "#{type.inspect} is not Adornment::Model::Any; for any value, write Adornment::Model::Any (#{type.inspect} shadows Any in this namespace)"
            when "Map", "Key"
              "#{type.inspect} is not Adornment::Model::#{short}; write Adornment::Model::#{short}[...] (#{type.inspect} shadows #{short} in this namespace)"
            else
              "unsupported field type #{type.inspect}; supported: #{Constraints::SCALARS.keys.map(&:inspect).join(', ')}, Model classes, List[...], Map[...]"
            end
          end
        end
      end
    end
  end
end

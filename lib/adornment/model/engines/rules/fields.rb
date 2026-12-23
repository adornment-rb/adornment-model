# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Rules
        # What a generated method needs of its class's fields, by their index: their {Rule}s, and what a
        # missing key gives.
        module Fields
          class << self
            # The rule of a field. In a method that returns an instance it is the type's rule, with the field's
            # custom validators. In one that returns a Hash (`validate_to_h`, `validate_to_wire`) it is one of three:
            #
            # - the same rule, built for that method: its nested classes then give Hashes themselves;
            # - that rule, then the serializer ({Dumped}), where a rule cannot write the value (a map's keys in a casing);
            # - the rule of the method that returns an instance, then the serializer: for a field that cannot be read
            #   as a Hash directly ({direct?}).
            # @return [Rule, Validated, Dumped]
            def rule(field, context)
              return validated(field, context) unless context.dump?

              output = context.entry.output
              return Dumped.new(validated(field, context.with(entry: context.entry.instance)), field[:type], output) unless direct?(field)

              rule = validated(field, context)
              Dumped.needed?(field, context.entry) ? Dumped.new(rule, field[:type], output) : rule
            end

            # @return [Object, Proc, Rejected] the default, the default factory, or the error of a missing key
            def missing(field, context)
              if field.key?(:default) then called?(field, context) ? -> { written(field, field[:default], context) } : field[:default]
              elsif (factory = field[:default_factory]) then -> { written(field, Frozen.copy(factory.call), context) }
              else context.rejected([IR.step(field)].freeze, :missing)
              end
            end

            # Whether what a missing key gives is called for each input: a factory, and a default that is written
            # (every Hash gets its own; and one that cannot be written raises only when it is used).
            def called?(field, context)
              field.key?(:default_factory) || (context.dump? && field.key?(:default) && %i[dto list map any any_of].include?(field[:type][:kind]))
            end

            # Whether a Hash is read directly, not as an instance that is written afterwards. Not with an
            # `Any` or an `AnyOf` in it (each is written in its own way), nor when a custom validator sees a
            # list, a map or a nested value: it must get what `validate` would give it.
            def direct?(field)
              nodes = IR.nodes(field[:type])
              return false if nodes.any? { |node| %i[any any_of].include?(node[:kind]) }

              seen = nodes.reject { |node| node[:validators].empty? }
              seen << field[:type] if field[:validators]
              seen.none? { |node| %i[dto list map].include?(node[:kind]) }
            end

            private

            def validated(field, context)
              path = [IR.step(field)].freeze
              rule = Rule.build(field[:type], path, context)
              field[:validators] ? Validated.new(rule, field[:validators], path, context) : rule
            end

            def written(field, value, context) = context.dump? ? context.entry.output.value(field[:type], value) : value
          end
        end
      end
    end
  end
end

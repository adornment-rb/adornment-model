# frozen_string_literal: true

module Adornment
  module Model
    module Schema
      # Checks a field's `default:` where it is declared: a literal must be what validating it would
      # give, at every level of the type; a factory only has to take no arguments.
      # @api private
      module Defaults
        class << self
          # @param node [Hash] the type's node ({Nodes.build})
          # @param default [Object, Proc]
          # @return [void]
          # @raise [DefinitionError]
          def check(node, default)
            return if Unset.equal?(default)
            return check_factory(default) if default.is_a?(Proc)

            if default.nil?
              return if node[:nullable]

              raise DefinitionError, "default: nil requires Optional[...]: #{node[:type].inspect} is not nullable"
            end
            case node[:kind]
            when :any then nil
            when :list then check_list(node, default)
            when :map then check_map(node, default)
            when :dto then check_model(node, default)
            else check_scalar(node, default)
            end
          end

          private

          def check_factory(factory)
            return if factory.arity.zero?

            raise DefinitionError, "default: a factory takes no arguments, this one takes #{factory.arity}"
          end

          def check_model(node, default)
            return if default.instance_of?(node[:class])

            raise DefinitionError, "default: must be a #{node[:class].inspect} instance, got #{default.inspect}"
          end

          def check_list(node, default)
            raise DefinitionError, "default: must be an Array, got #{default.inspect}" unless default.is_a?(Array)

            check_constraints(node, default)
            default.each { |item| check(node[:item], item) }
          end

          # Each key must be exactly of the key type, as a value of a scalar type must.
          def check_map(node, default)
            raise DefinitionError, "default: must be a Hash, got #{default.inspect}" unless default.is_a?(Hash)

            check_constraints(node, default)
            default.each do |key, value|
              check_scalar(node[:key], key)
              check(node[:value], value)
            end
          end

          def check_scalar(node, default)
            kind = node[:kind]
            facts = Constraints::KINDS.fetch(kind)
            raise DefinitionError, "default: must be finite, got #{default.inspect}" if facts.finite && ::Float === default && !default.finite?
            raise DefinitionError, "default: must be #{Messages::TYPES.fetch(kind)} (#{node[:type].inspect}), got #{default.inspect}" unless Constraints.member?(kind, default)
            raise DefinitionError, "default: must be valid UTF-8, got #{default.dump}" if facts.text && !Text.valid?(default)

            check_constraints(node, default)
          end

          def check_constraints(node, default)
            option, declared = node[:constraints].find { |each, value| !Constraints.holds?(each, value, default) }
            raise DefinitionError, "default: #{default.inspect} does not meet #{option}: #{declared.inspect}" if option
          end
        end
      end
    end
  end
end

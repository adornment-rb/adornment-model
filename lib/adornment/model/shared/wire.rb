# frozen_string_literal: true

module Adornment
  module Model
    module Shared
      # A model's fields under their names outside Ruby ({IR.key}): what `to_wire` gives, and what
      # `to_json` and adornment-api write. A nested value is written by its declared class, as `to_h`
      # dumps it; one inside an `Any` or an `AnyOf` by its own. {Unset} fields are left out.
      # @api private
      module Wire
        class << self
          # @param klass [Class] the declared class
          # @param dto [InstanceMethods] an instance of it, or of a subclass
          # @return [Hash{String => Object}]
          def dump(klass, dto)
            klass.schema[:fields].each_with_object({}) do |field, out|
              value = dto.public_send(field[:name])
              out[IR.key(field)] = value(field[:type], value) unless Unset.equal?(value)
            end
          end

          # Whether the names of `klass`, or of a class its fields lead to, may differ from the Ruby
          # ones: when they cannot, `to_h` writes the same JSON faster.
          # @param klass [Class]
          # @return [Boolean]
          def renames?(klass)
            found = klass.instance_variable_get(:@__model_renames)
            return found unless found.nil?

            klass.instance_variable_set(:@__model_renames, reach?(klass, {}.compare_by_identity))
          end

          # @param node [Hash] the type node of `value`
          # @return [Object] the value as it is written
          def value(node, value)
            case node[:kind]
            when :dto then node[:class] === value ? dump(node[:class], value) : value
            when :list then ::Array === value ? value.map { |item| value(node[:item], item) } : value
            when :map then ::Hash === value ? value.transform_values { |item| value(node[:value], item) } : value
            when :any, :any_of then any(value)
            else value
            end
          end

          private

          def reach?(klass, seen)
            return false if seen.key?(klass)

            seen[klass] = true
            klass.schema[:fields].any? do |field|
              field.key?(:key) || IR.nodes(field[:type]).any? do |node|
                %i[any any_of].include?(node[:kind]) || (node[:class] && reach?(node[:class], seen))
              end
            end
          end

          def any(value)
            case value
            when InstanceMethods then dump(value.class, value)
            when ::Array then value.map { |item| any(item) }
            when ::Hash then value.transform_values { |item| any(item) }
            else value
            end
          end
        end
      end
    end
  end
end

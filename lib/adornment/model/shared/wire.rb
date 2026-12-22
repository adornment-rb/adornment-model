# frozen_string_literal: true

module Adornment
  module Model
    module Shared
      # The names adornment-api 0.1 calls {Serializer} by. Nothing in this gem uses them.
      # @api private
      module Wire
        # @return [Hash{String => Object}] the fields of `klass` in `dto`, as `to_wire` writes them
        def self.dump(klass, dto) = klass.__model_to_wire(dto)

        # @return [Object] a value of the type node, as `to_wire` writes it
        def self.value(node, value) = Serializer::TO_WIRE[:declared].value(node, value)

        # @return [Boolean] see {Serializer.renames?}
        def self.renames?(klass) = Serializer.renames?(klass)
      end
    end
  end
end

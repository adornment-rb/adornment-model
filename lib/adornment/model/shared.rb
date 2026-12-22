# frozen_string_literal: true

module Adornment
  module Model
    # The methods every class gets from the model, whichever engine compiled it: the instance
    # initializer ({Initializer}), `to_h` and `to_wire` ({Serializer}) and the class-level entry points
    # ({Validation}, with `validate_to_h`'s default).
    module Shared
      MODULE_NAME = Module.instance_method(:name)
      private_constant :MODULE_NAME

      class << self
        # @param klass [Class]
        # @param ir [Hash] the class's {IR}
        # @return [void]
        def install(klass, ir)
          Initializer.install(klass, ir)
          Serializer::TO_H.install(klass, ir)
          Serializer::TO_WIRE[:declared].install(klass, ir)
          Validation.install(klass, ir)
        end

        # @param ir [Hash]
        # @return [Array<String>] the field names, each checked again: they are printed into source
        # @raise [DefinitionError] for a name that is not an identifier
        def field_names(ir)
          ir[:fields].map do |field|
            name = field[:name].name
            raise DefinitionError, "field name #{name.inspect} is not an identifier" unless Attach::NAME.match?(name)

            name
          end
        end

        # @param klass [Class]
        # @return [String] the class's name for messages and backtrace labels (Module's own `name`)
        def label(klass) = MODULE_NAME.bind_call(klass) || "anonymous DTO class"
      end
    end
  end
end

require_relative "shared/initializer"
require_relative "shared/validation"
require_relative "shared/wire"

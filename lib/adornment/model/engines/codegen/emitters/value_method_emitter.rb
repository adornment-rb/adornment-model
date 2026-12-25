# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # The method `validate(value)` of a value outside any class: the checks of its type alone.
        # @api private
        class ValueMethodEmitter < Emitter
          # @param node [Hash] an IR type node
          # @param entry [EntryPoint] the method nested classes are validated with
          def emit(node, entry)
            at = Place.value(entry)
            block("def self.validate(#{at.var})") do
              line "errors = nil" # first: no constant may follow it ({Emitter})
              line "given = #{at.var}"
              value_in_place(node, at)
              line "return MODEL_FAILURE.new(errors, given, #{ref(:node) { node }}, :#{part.input_casing || part.style}) if errors"
              line at.var
            end
          end
        end
      end
    end
  end
end

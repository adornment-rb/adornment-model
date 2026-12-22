# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # Emits the literal of a finite Integer or Float: the only declared values that are printed
        # into generated source. The printed text is checked against the literal grammar too, so a
        # redefined `Integer#inspect` or `Float#inspect` cannot smuggle code in.
        # @api private
        module Literal
          # Integer and Float literal text, as `inspect` prints finite values.
          INTEGER = /\A-?[0-9]+\z/
          FLOAT = /\A-?[0-9]+\.[0-9]+(?:e[+-][0-9]+)?\z/

          # @param value [Integer, Float] a finite number
          # @return [String] Ruby source that evaluates to `value`
          # @raise [DefinitionError] for any other value, or text that is not a plain literal
          def self.emit(value)
            grammar = if ::Integer === value then INTEGER
                      elsif ::Float === value && value.finite? then FLOAT
                      end
            raise DefinitionError, "not an emittable literal: #{value.class}" unless grammar

            text = value.inspect
            raise DefinitionError, "#{value.class}#inspect printed something that is not a literal" unless ::String === text && grammar.match?(text)

            text
          end
        end
      end
    end
  end
end

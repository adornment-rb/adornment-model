# frozen_string_literal: true

module Adornment
  module Model
    module Schema
      # What a field says about itself to whoever reads its JSON Schema, and a class with its
      # `description:`. It never changes what is accepted: only {JSONSchema} reads it.
      #
      # - `title:`, `description:`: text, written as it is (Markdown too).
      # - `examples:`: values as they are sent. They are not checked against the type.
      # - `deprecated:`: true or false.
      # @api private
      module Documentation
        KEYWORDS = %i[title description examples deprecated].freeze
        # Of a field that says nothing.
        NOTHING = {}.freeze

        class << self
          # @param given [Hash{Symbol => Object}] of {KEYWORDS}
          # @return [Hash{Symbol => Object}] the same, the examples as JSON reads them back
          # @raise [DefinitionError] for a value of the wrong kind
          def check(given)
            given.to_h do |keyword, value|
              problem = problem(keyword, value)
              raise DefinitionError, problem if problem

              [keyword, keyword == :examples ? json(value) : value]
            end
          end

          # @param keyword [Symbol] one of {KEYWORDS}
          # @param value [Object]
          # @return [String, nil] what is wrong with the value
          def problem(keyword, value)
            expected = case keyword
                       when :deprecated then "true or false" unless [true, false].include?(value)
                       when :examples then "an Array of JSON values" unless value.is_a?(Array) && json(value)
                       else
                         if !value.is_a?(String) then "a String"
                         elsif !Text.valid?(value) then "valid UTF-8"
                         end
                       end
            "#{keyword}: must be #{expected}, got #{value.inspect}" if expected
          end

          private

          # @return [Object, nil] the value as JSON reads it back, a model instance under its names outside
          #   Ruby; nil for one JSON cannot hold (an object, text that is not UTF-8, more than 100 levels)
          def json(value)
            JSONSchema.json(Serializer::TO_WIRE.fetch(:declared).any(value)) if JSONSchema.json_value?(value)
          rescue JSON::JSONError
            nil
          end
        end
      end
    end
  end
end

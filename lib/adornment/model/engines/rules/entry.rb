# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Rules
        # One generated method of a class: what it reads and what it returns.
        #
        # | method                          | reads                    | returns                |
        # |---------------------------------|--------------------------|------------------------|
        # | `__model_validate_str` / `_sym` | String / Symbol keys     | the instance           |
        # | `__model_json_str` / `_sym`     | the same, from JSON      | the instance           |
        # | `__model_validate_to_h_*`       | String / Symbol keys     | what `to_h` would give |
        # | `__model_validate_str_camel`    | keys in the casing       | the instance           |
        # | `__model_json_str_camel`        | the same, from JSON      | the instance           |
        # | `__model_validate_to_wire_camel`| String keys              | what `to_wire` gives   |
        # | `__model_validate_attributes`   | an object ({Attributes}) | the instance           |
        # | `__model_validate_attributes_to_h` | an object             | what `to_h` would give |
        # | `__model_validate_attributes_to_wire_camel` | an object    | what `to_wire` gives   |
        Entry = Data.define(:name, :symbols, :json, :attributes, :casing, :output) do
          # @param symbols [Boolean] whether it reads Symbol keys, not String keys
          # @param json [Boolean] whether its input comes from the JSON parser (text is converted as JSON allows)
          # @param attributes [Boolean] whether it reads an application object ({Attributes}), not a Hash's keys
          # @param casing [Symbol, nil] the casing its keys are in ({Casing})
          # @param output [Symbol, Serializer] `:instance`, or what writes the Hash the method returns
          def initialize(name:, symbols: false, json: false, attributes: false, casing: nil, output: :instance) = super

          # Whether it returns a Hash, not an instance.
          def dump? = output != :instance
          # Whether that Hash is in a casing.
          def wire? = output.is_a?(Serializer::ToWire)
          # The key it reads a field by.
          def key(field) = symbols ? field[:name] : -IR.key(field)
          # The method giving the instance for the same input.
          def instance = Entry.fetch(attributes ? :__model_validate_attributes : (symbols ? :__model_validate_sym : :__model_validate_str))
          # What a {Failure} calls its keys.
          def keys = attributes ? :attributes : casing || (symbols ? :symbol : :string)
          # The constants of the class its source refers to.
          def table = :"MODEL_#{name.to_s.delete_prefix('__model_').upcase}"
        end

        class Entry
          ALL = [
            new(name: :__model_validate_str), new(name: :__model_json_str, json: true),
            new(name: :__model_validate_sym, symbols: true), new(name: :__model_json_sym, symbols: true, json: true),
            new(name: :__model_validate_to_h_str, output: Serializer::TO_H), new(name: :__model_validate_to_h_sym, symbols: true, output: Serializer::TO_H),
            new(name: :__model_validate_attributes, attributes: true),
            new(name: :__model_validate_attributes_to_h, attributes: true, output: Serializer::TO_H),
            *Casing::RENAMING.flat_map do |casing|
              [new(name: :"__model_validate_str_#{casing}", casing: casing), new(name: :"__model_json_str_#{casing}", json: true, casing: casing),
               new(name: :"__model_validate_to_wire_#{casing}", output: Serializer::TO_WIRE.fetch(casing)),
               new(name: :"__model_validate_attributes_to_wire_#{casing}", attributes: true, output: Serializer::TO_WIRE.fetch(casing))]
            end
          ].to_h { |entry| [entry.name, entry] }.freeze

          def self.fetch(name) = ALL.fetch(name)
        end
      end
    end
  end
end

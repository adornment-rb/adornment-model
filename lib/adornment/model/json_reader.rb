# frozen_string_literal: true

module Adornment
  module Model
    # An optional shortcut of `validate_json`: a reader takes JSON text to an instance with no Hash in
    # between. adornment-model-native has one, written in Rust; this gem has none.
    #
    # A reader never reports an error. It returns the instance `validate_json` would, or nil for any
    # text it is not sure about, and then the text is read as always: JSON.parse, then the engine. So
    # the rules and the messages stay in one place, and giving up costs only the time spent until then.
    #
    # The contract, for `Adornment::Model.json_reader = reader`:
    #
    # - `reader.build(klass, casing = nil)`: an object whose `read(source)` returns an instance or nil, or nil
    #   when no text of this class can be read this way. Called once per class, on its first `validate_json`. A
    #   framework that parses JSON itself gives a casing (`:declared` for none), and gets the instance that
    #   `klass.cased(casing).validate(JSON.parse(source))` would return.
    module JSONReader
      # A class's `validate_json` with a reader. The constant is private to the class.
      SOURCE = <<~RUBY
        def self.__model_validate_json(source)
          MODEL_JSON_READER.read(source) || __model_parse_json(source)
        end
      RUBY

      class << self
        # Makes the class's first `validate_json` build its reader: only then is every class it can reach
        # compiled (they may nest each other). The class keeps {Model.json_reader} as it is now.
        # @param klass [Class] a class being compiled
        # @return [void]
        def install_stub(klass)
          klass.instance_variable_set(:@__model_json_reader, Model.json_reader)
          klass.singleton_class.alias_method(:__model_parse_json, :__model_validate_json)
          klass.define_singleton_method(:__model_validate_json) { |source| JSONReader.install(klass).__model_validate_json(source) }
        end

        # Builds the class's reader, unless it was built or the class was compiled without one: nil gives the
        # class the `validate_json` without a reader back.
        # @param klass [Class] a compiled class
        # @return [Class] klass
        def install(klass)
          Compilation::LOCK.synchronize do
            readers = klass.instance_variable_get(:@__model_json_reader)
            next if readers.nil? || klass.const_defined?(:MODEL_JSON_READER, false)

            reader = readers.build(klass)
            klass.const_set(:MODEL_JSON_READER, reader)
            klass.send(:private_constant, :MODEL_JSON_READER)
            if reader
              klass.class_eval(SOURCE, "(adornment-model) #{Shared.label(klass)} validate_json", 1)
            else
              klass.singleton_class.alias_method(:__model_validate_json, :__model_parse_json)
            end
            Compilation.rebind(klass, [:__model_validate_json])
          end
          klass
        end
      end
    end
  end
end

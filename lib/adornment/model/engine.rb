# frozen_string_literal: true

module Adornment
  module Model
    # The contract between the model and its engines. An engine is a module with:
    #
    # - `SUPPORTS`: the {IR::FEATURES} it implements. A class using any other feature does not
    #   compile with it ({.check_supported!}); no engine falls back to another.
    # - `install(klass, ir)`: defines the {REQUIRED} methods on the class's singleton class from
    #   its {IR} (frozen plain data: the engine reads nothing else, and never re-normalizes it).
    #
    # - `value_validator(node, config, casing, json: false)`, optional: what validates one value outside any class
    #   (see {.value_validator}). The plain engine's is used for an engine without one.
    #
    # An engine may generate some of its methods on their first call, as codegen does for the key
    # style a class does not declare. It then has optional methods that generate them at once, for an
    # app that must not compile at request time:
    #
    # - `install_keys(klass, style)`: the {REQUIRED} methods of a key style (`:string`, `:symbol`);
    # - `install_to_h(klass, style)`: the method behind `validate_to_h` for a key style, with what it
    #   calls. Without its own, a class's `validate_to_h` is the model's (`validate`, then `to_h`; see
    #   {Shared::Validation});
    # - `install_attributes(klass, casing)`: `validate_attributes` and `validate_attributes_to_h`, or in a
    #   casing `validate_attributes_to_wire`. Without its own, a class's are the model's ({Attributes}).
    #
    # Engines are named in {ENGINES}; a class picks one with `Adornment::Model[engine: ...]`,
    # inherited by subclasses, else {Model.default_engine} (see {.resolve}).
    module Engine
      # What an engine defines on each class. The validate methods return the instance or a
      # {Failure} (an instance built with the shared `allocate.__model_init(...)`); on a class
      # whose IR is `recursive: true` they take `(input, depth = 0)`. `__model_json_*` receive
      # what JSON.parse returned. Everything else a class has is the model's ({Shared}).
      REQUIRED = %i[__model_validate_str __model_validate_sym __model_json_str __model_json_sym].freeze

      # Engine name => the engine, in a lambda because the engines are loaded after this file.
      ENGINES = {
        codegen: -> { Engines::Codegen::Engine },
        plain: -> { Engines::Plain::Engine },
        rules: -> { Engines::Rules::Engine }
      }.freeze

      # A class uses features its engine does not support (raised when it compiles).
      class Unsupported < NotImplementedError; end

      # An engine that broke the contract (its `install` left a {REQUIRED} method undefined).
      class ContractError < StandardError; end

      MODULE_NAME = Module.instance_method(:name)
      private_constant :MODULE_NAME

      class << self
        # The class's engine name: its own `engine:`, else its parent's, else
        # {Model.default_engine}. Read at compilation.
        # @param klass [Class]
        # @return [Symbol]
        def resolve(klass) = klass.model_config.engine || Model.default_engine

        # @param name [Symbol] a key of {ENGINES}
        # @return [Module] the engine
        def fetch(name) = ENGINES.fetch(name).call

        # What validates one value of a type outside any class: a {TypeAdapter}'s, and each member of an
        # `AnyOf` ({AnyOf::Reader}). Made by {Model.default_engine}. The model classes inside the type
        # are read by their own compiled methods, in a casing by those it was installed on
        # ({Casing.install}).
        # @param node [Hash] an IR type node
        # @param mode [Symbol] a key of {Coerce::TABLES}; the rest is {DEFAULT_CONFIG}'s
        # @param casing [Symbol] one of {Casing::STYLES}
        # @param json [Boolean] whether the values come from JSON.parse: read as `validate_json` reads a field
        # @return [#validate] `validate(value)` returns the value as a field stores it, or a {Failure}
        def value_validator(node, mode:, casing: :declared, json: false)
          engine = fetch(Model.default_engine)
          engine = Engines::Plain::Engine unless engine.respond_to?(:value_validator)
          engine.value_validator(node, DEFAULT_CONFIG.with(mode: mode).to_h.except(:engine), casing, json: json)
        end

        # @param name [Symbol]
        # @param engine [Module]
        # @param klass [Class]
        # @param ir [Hash]
        # @raise [Unsupported] (a NotImplementedError) when the class uses features the engine does
        #   not support
        def check_supported!(name, engine, klass, ir)
          missing = ir[:features] - engine::SUPPORTS
          return if missing.empty?

          raise Unsupported, "engine #{name.inspect} does not support #{missing.map(&:inspect).join(', ')}, " \
                                     "used by #{label(klass)}"
        end

        # @param name [Symbol]
        # @param klass [Class]
        # @raise [ContractError] when a {REQUIRED} method is not the engine's own
        def check_installed!(name, klass)
          missing = REQUIRED.reject { |method| installed?(klass, method) }
          return if missing.empty?

          raise ContractError, "engine #{name.inspect} did not define #{missing.join(', ')} on #{label(klass)}"
        end

        private

        # Defined on the class itself: not inherited, and not a stub ({Compilation::Stubs}).
        def installed?(klass, method)
          singleton = klass.singleton_class
          singleton.public_method_defined?(method, false) || singleton.private_method_defined?(method, false)
        end

        def label(klass) = MODULE_NAME.bind_call(klass) || klass.inspect
      end
    end
  end
end

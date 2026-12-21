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
    # Optional: `install_to_h(klass)`, for an engine that generates the methods behind
    # `validate_to_h` on their first call (codegen): generates them now
    # ({Compilation.compile_to_h}). Without its own, a class's `validate_to_h` is the model's
    # (`validate`, then `to_h`; see {Shared::Validation}).
    #
    # Engines are named in {ENGINES}; a class picks one with `Adornment::Model[engine: ...]`,
    # inherited by subclasses, else {Model.default_engine} (see {.resolve}).
    module Engine
      # What an engine defines on each class. The validate methods return the instance or a
      # {Failure} (an instance built with the shared `allocate.__model_init(...)`); on a class
      # whose IR is `recursive: true` they take `(input, depth = 0)`. `__model_json_*` receive
      # what JSON.parse returned. Everything else a class has is the model's ({Shared}).
      REQUIRED = %i[__model_validate_str __model_validate_sym __model_json_str __model_json_sym].freeze

      # Engine name => how to load it. Native lives in its own gem, loaded only when chosen.
      ENGINES = {
        codegen: -> { Engines::Codegen::Engine },
        plain: -> { Engines::Plain::Engine },
        native: lambda do
          require "adornment/model/native"
          Native::Engine
        rescue LoadError => e
          raise unless e.path == "adornment/model/native"

          raise LoadError, "engine: :native needs the adornment-model-native gem"
        end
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

        # Defined on the class itself, and not the stub that compiles it ({Compilation::Stubs}).
        def installed?(klass, method)
          singleton = klass.singleton_class
          return false unless singleton.public_method_defined?(method, false) || singleton.private_method_defined?(method, false)

          singleton.instance_method(method).source_location != Compilation::Stubs.instance_method(method).source_location
        end

        def label(klass) = MODULE_NAME.bind_call(klass) || klass.inspect
      end
    end
  end
end

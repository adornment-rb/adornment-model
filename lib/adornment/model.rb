# frozen_string_literal: true

require "monitor"
require "adornment/core"

require_relative "model/version"

module Adornment
  # Validating data transfer objects whose schemas are compiled into Ruby methods.
  #
  #   require "adornment/model"
  #
  #   class User
  #     include Adornment::Model[mode: :lax, extra: :forbid]
  #
  #     Field(Integer, gt: 0)
  #     attr_reader :id
  #
  #     Field(String, min_length: 1, max_length: 50)
  #     attr_reader :name
  #   end
  #
  #   User.validate("id" => "7", "name" => "Ada") # => #<User id=7, name="Ada">
  #   User.validate("id" => 0)                     # => #<Adornment::Model::Failure ...>
  #
  # The first use of a class (`validate`, `validate!`, `new`, `schema`, or {.compile_all!})
  # compiles it with its engine ({Compilation}; the default engine, `:codegen`, generates Ruby
  # methods); later calls run the installed methods directly. Fields cannot be added after that.
  #
  # Layout: declaration ({Configuration}, {Field}, {Registration}), the schema ({IR}),
  # compilation and engines ({Compilation}, {Engine}, {Engines}), runtime support ({Error},
  # {Failure}, {Coerce}) and the class API ({ClassMethods}, {InstanceMethods}).
  module Model
    @default_engine = :codegen
  end
end

require_relative "model/messages"
require_relative "model/errors"
require_relative "model/config"
require_relative "model/coerce"
require_relative "model/temporal"
require_relative "model/frozen"
require_relative "model/any"
require_relative "model/any_of"
require_relative "model/unset"
require_relative "model/map"
require_relative "model/list"
require_relative "model/optional"
require_relative "model/constraints"
require_relative "model/json"
require_relative "model/validates"
require_relative "model/field"
require_relative "model/registration"
require_relative "model/ir"
require_relative "model/engine"
require_relative "model/compilation"
require_relative "model/shared"
require_relative "model/class_methods"
require_relative "model/casing"
require_relative "model/engines/codegen/emitters"
require_relative "model/engines/codegen/views"
require_relative "model/engines/codegen/renderer"
require_relative "model/engines/codegen/compiler"
require_relative "model/engines/codegen/engine"
require_relative "model/engines/plain/checks"
require_relative "model/engines/plain/interpreter"
require_relative "model/engines/plain/engine"
require_relative "model/json_schema"
require_relative "model/type_adapter"

module Adornment
  module Model
    class << self
      # @param config [Hash] `mode:` (:lax | :strict), `extra:` (:ignore | :forbid),
      #   `keys:` (:string | :symbol), `max_depth:`, `pattern_timeout:`, `engine:` and `frozen:`
      #   (see {Config}); only the given keys override the defaults (or, in a subclass, the
      #   parent's configuration)
      # @return [Configuration] the module to include
      # @raise [ArgumentError] for unknown keys or values
      def [](**config) = Configuration.new(config)

      # @param klass [Object]
      # @return [Boolean] whether `klass` is a Model class
      def model?(klass) = klass.is_a?(Class) && klass < InstanceMethods || false

      # @return [Symbol] the engine of a class that names none and inherits none: `:codegen`
      #   unless set. Read when a class compiles.
      attr_reader :default_engine

      # @param name [Symbol] a key of {Engine::ENGINES}
      # @raise [ArgumentError] for an unknown engine
      def default_engine=(name)
        unless Engine::ENGINES.key?(name)
          raise ArgumentError, "default_engine: must be one of #{Engine::ENGINES.keys.map(&:inspect).join(', ')}, got #{name.inspect}"
        end

        @default_engine = name
      end

      # @return [Array<Class>] the Model classes that are still reachable
      def classes = Compilation::REGISTRY.keys

      # Compiles every reachable Model class (for production boot, so no request pays for it).
      # @return [Array<Class>] the classes
      # @raise [DefinitionError] for a class whose declaration cannot compile
      def compile_all!
        list = classes
        list.each(&:__model_compile!)
        list
      end

      private

      def append_features(_base)
        raise ArgumentError, "use include Adornment::Model[...] (configuration, or [] for the defaults), " \
                             "not bare Adornment::Model"
      end

      def prepend_features(_base) = raise(ArgumentError, "use include Adornment::Model[...], not prepend")
      def extend_object(_base) = raise(ArgumentError, "use include Adornment::Model[...], not extend")
    end
  end
end

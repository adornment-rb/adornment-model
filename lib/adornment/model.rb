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
  # Layout: declaration ({Configuration}, {Field}, {Attach}), the schema ({Schema}, {IR}),
  # compilation and engines ({Compilation}, {Engine}, {Engines}), writing ({Serializer}), runtime
  # support ({Error}, {Failure}, {Coerce}) and the class API ({ClassMethods}, {InstanceMethods}).
  module Model
    @default_engine = :codegen
  end
end

require_relative "model/errors/messages"
require_relative "model/errors/error"
require_relative "model/errors/failure"
require_relative "model/errors/locate"
require_relative "model/errors/input"
require_relative "model/declaration/config"
require_relative "model/coercion/coerce"
require_relative "model/coercion/temporal"
require_relative "model/coercion/any_of"
require_relative "model/frozen"
require_relative "model/types/any"
require_relative "model/types/any_of"
require_relative "model/types/boolean"
require_relative "model/types/unset"
require_relative "model/types/map"
require_relative "model/types/list"
require_relative "model/types/optional"
require_relative "model/schema/constraints"
require_relative "model/schema/documentation"
require_relative "model/schema/keywords"
require_relative "model/schema/nodes"
require_relative "model/schema/defaults"
require_relative "model/schema/ir"
require_relative "model/schema/features"
require_relative "model/schema/unbounded"
require_relative "model/schema/builder"
require_relative "model/attributes"
require_relative "model/json"
require_relative "model/json_reader"
require_relative "model/declaration/validates"
require_relative "model/declaration/field"
require_relative "model/declaration/registration"
require_relative "model/engine"
require_relative "model/compilation"
require_relative "model/shared"
require_relative "model/class_methods"
require_relative "model/casing"
require_relative "model/serialization/serializer"
require_relative "model/engines/codegen/literal"
require_relative "model/engines/codegen/conditions"
require_relative "model/engines/codegen/part"
require_relative "model/engines/codegen/table"
require_relative "model/engines/codegen/place"
require_relative "model/engines/codegen/plan"
require_relative "model/engines/codegen/comments"
require_relative "model/engines/codegen/dump"
require_relative "model/engines/codegen/emitters/emitter"
require_relative "model/engines/codegen/emitters/scalar_emitter"
require_relative "model/engines/codegen/emitters/any_emitter"
require_relative "model/engines/codegen/emitters/model_emitter"
require_relative "model/engines/codegen/emitters/list_emitter"
require_relative "model/engines/codegen/emitters/map_emitter"
require_relative "model/engines/codegen/emitters/field_emitter"
require_relative "model/engines/codegen/emitters/method_emitter"
require_relative "model/engines/codegen/emitters/value_method_emitter"
require_relative "model/engines/codegen/writer"
require_relative "model/engines/codegen/compiler"
require_relative "model/engines/codegen/value_compiler"
require_relative "model/engines/codegen/engine"
require_relative "model/engines/plain/checks"
require_relative "model/engines/plain/interpreter"
require_relative "model/engines/plain/engine"
require_relative "model/engines/rules/rule"
require_relative "model/engines/rules/scalars"
require_relative "model/engines/rules/containers"
require_relative "model/engines/rules/entry"
require_relative "model/engines/rules/fields"
require_relative "model/engines/rules/fast_check"
require_relative "model/engines/rules/compiler"
require_relative "model/engines/rules/engine"
require_relative "model/json_schema/pattern"
require_relative "model/json_schema"
require_relative "model/type_adapter"

module Adornment
  module Model
    class << self
      # @param config [Hash] `mode:` (:lax | :strict), `extra:` (:ignore | :forbid),
      #   `keys:` (:string | :symbol), `max_depth:`, `pattern_timeout:`, `engine:` and `frozen:`
      #   (see {Config}); only the given keys override the defaults (or, in a subclass, the
      #   parent's configuration). `description:` says what the class is, in its JSON Schema; a
      #   subclass does not inherit it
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

      # @return [#build, nil] what reads the JSON text of the classes compiled from now on ({JSONReader}):
      #   nil (JSON.parse, then the engine) unless a gem sets it
      attr_accessor :json_reader

      # What writes an output (whatever `validate_attributes` reads) as JSON text, with no Hash in between, for
      # a framework that sends it: this gem never calls it. nil unless a gem sets it; adornment-model-native
      # has one, written in Rust.
      #
      # `build(klass, casing)` gives an object whose `write(output)` returns the JSON of
      # `klass.cased(casing).validate_attributes_to_wire(output)`, or nil for an output it is not sure about: that
      # one is then validated and written as always, so its readers may be called twice. An exception they
      # raise goes on to the caller. `build` is nil for a class that has no output it can write.
      # @return [#build, nil]
      attr_accessor :json_writer

      # @return [Array<Class>] the Model classes that are still reachable
      def classes = Compilation::REGISTRY.keys

      # Compiles every reachable Model class for both key styles (for production boot, so no request
      # pays for it).
      # @return [Array<Class>] the classes
      # @raise [DefinitionError] for a class whose declaration cannot compile
      def compile_all!
        list = classes
        list.each { |klass| Compilation.compile_keys(klass) }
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

# frozen_string_literal: true

module Adornment
  module Model
    # One type validated on its own, outside a class (Pydantic's `TypeAdapter`): the same checks,
    # coercions, error codes and messages as a field of that type, because it is one. The type and
    # its keywords are what `Field` takes.
    #
    #   ids = Adornment::Model::TypeAdapter[List[Integer, gt: 0], max_items: 10]
    #   ids.validate(["1", "2"])  # => [1, 2]
    #   ids.validate(["0"])       # => #<Adornment::Model::Failure 0: Input should be greater than 0>
    #   ids.json_schema           # => { "type" => "array", "items" => {...}, "maxItems" => 10 }
    #
    # Error paths start at the value (`[]` is the value itself, `[0]` its first item), and each
    # error's `input` is read from the value. It is built (and its type checked) when created; it
    # compiles one anonymous Model class with one field.
    #
    # `casing:` reads and writes the model classes inside the type in a key casing ({Casing}):
    # `TypeAdapter[List[UserIn], casing: :camel]` reads `[{"fullName" => ...}]`.
    #
    # A {Field} already built (a subclass's included, such as adornment-api's parameters) is
    # compiled as it is, the same object, as if it were declared above the field's reader:
    #
    #   Adornment::Model::TypeAdapter[Adornment::Model::Field.new(Integer, gt: 0)]
    class TypeAdapter
      # The field name of the class behind it.
      NAME = :value

      # @return [Class] the anonymous Model class whose one field is the type
      attr_reader :model
      # @return [Symbol] the key casing of the model classes inside the type ({Casing::STYLES})
      attr_reader :casing

      # @param type [Object, Field] a field type, or a built Field (then without keywords)
      # @param mode [Symbol] `:lax` (default) or `:strict`
      # @param casing [Symbol] one of {Casing::STYLES} (`:declared`, the default: the declared names)
      # @param constraints [Hash] the type's keywords, as `Field` takes them
      # @raise [DefinitionError]
      def self.[](type, mode: :lax, casing: :declared, **constraints) = new(type, mode: mode, casing: casing, **constraints)

      def initialize(type, mode: :lax, casing: :declared, **constraints)
        raise ArgumentError, "casing #{Casing.problem(casing)}" if Casing.problem(casing)

        model = Class.new
        model.include(Model[mode: mode])
        if type.is_a?(Field)
          raise ArgumentError, "a built Field takes no keywords, got #{constraints.keys.map { |k| "#{k}:" }.join(', ')}" unless constraints.empty?
        else
          type = Field.new(type, **constraints)
        end
        # Given, not declared: a declaration here would drop those of a class body being read
        # (`Get "/x"` above a `Params` that builds an adapter).
        model.instance_variable_set(:@__model_given, { NAME => type }.freeze)
        type.move_location(model, NAME) # it never attaches to a reader
        model.attr_reader(NAME)
        # Its one field is always `"value"`: only the classes inside the type take a casing.
        model.instance_variable_set(:@__model_casing_exempt, true)
        model.__model_compile!
        cased(model, model.schema[:fields].first[:type], casing)
      end

      # @param casing [Symbol] one of {Casing::STYLES}
      # @return [TypeAdapter] the same type, its model classes in `casing` (self when it is this one's)
      def with_casing(casing)
        return self if casing == @casing
        raise ArgumentError, "casing #{Casing.problem(casing)}" if Casing.problem(casing)

        self.class.allocate.tap { |adapter| adapter.send(:cased, @model, @node, casing) }
      end

      # @return [Hash] the type's IR node (see {IR})
      def node = @node

      # @param value [Object]
      # @return [Object, Failure] the validated value (frozen as a field stores it), or a Failure
      def validate(value)
        result = @reader.validate({ "value" => value })
        return result.value unless result.instance_of?(Failure)

        errors = result.errors.map { |error| Error.new(error.path.drop(1), error.code, error.message, error.ctx) }
        Failure.new(errors, value, @node, @keys)
      end

      # @return [Object] the validated value
      # @raise [ValidationError]
      def validate!(value)
        result = validate(value)
        raise ValidationError.new(@model, result) if result.instance_of?(Failure)

        result
      end

      # @param generator [JSONSchema::Generator, nil] where nested classes go: the caller collects
      #   its definitions; without one, the schema is self-contained (they are under `$defs`)
      # @param mode [Symbol] `:input` or `:output`
      # @return [Hash] the type's JSON Schema
      def json_schema(generator = nil, mode: :input)
        return generator.node(@node, mode) if generator

        generator = JSONSchema::Generator.new(casing: @casing)
        schema = generator.node(@node, mode)
        defs = generator.definitions
        defs.empty? ? schema : schema.merge("$defs" => defs.sort.to_h)
      end

      def inspect = "#<Adornment::Model::TypeAdapter #{@model.schema[:fields].first[:type][:kind]}#{" #{@casing}" unless @casing == :declared}>"

      private

      def cased(model, node, casing)
        @model = model
        @node = node
        @casing = casing
        # What reads `{ "value" => ... }`: the class, or its variant in the casing.
        @reader = casing == :declared ? model : Casing.variant(model, casing)
        # The key style its errors' inputs are read in ({Locate}).
        @keys = casing == :declared ? :string : casing
        freeze
      end
    end
  end
end

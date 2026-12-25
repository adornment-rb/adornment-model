# frozen_string_literal: true

module Adornment
  module Model
    # One type validated on its own, outside a class: the same checks,
    # coercions, error codes and messages as a field of that type. The type and
    # its keywords are what `Field` takes.
    #
    #   ids = Adornment::Model::TypeAdapter[List[Integer, gt: 0], max_items: 10]
    #   ids.validate(["1", "2"])  # => [1, 2]
    #   ids.validate(["0"])       # => #<Adornment::Model::Failure 0: Input should be greater than 0>
    #   ids.json_schema           # => { "type" => "array", "items" => {...}, "maxItems" => 10 }
    #
    # Error paths start at the value (`[]` is the value itself, `[0]` its first item), and each
    # error's `input` is read from the value. The type is checked, and its validator made
    # ({Engine.value_validator}), when the adapter is created.
    #
    # `casing:` reads and writes the model classes inside the type in a key casing ({Casing}):
    # `TypeAdapter[List[UserIn], casing: :camel]` reads `[{"fullName" => ...}]`.
    #
    # A {Field} already built (a subclass's included, such as adornment-api's parameters) gives its
    # type and constraints. Its default is not used: there is no key to be missing. Nor is what it says
    # about itself ({Schema::Documentation}), which is for whoever uses the value.
    #
    #   Adornment::Model::TypeAdapter[Adornment::Model::Field.new(Integer, gt: 0)]
    class TypeAdapter
      # The keywords of `Field` that say something about the field, not about its type.
      OF_A_FIELD = [:default, :key, *Schema::Documentation::KEYWORDS].freeze
      private_constant :OF_A_FIELD

      # @return [Hash] the type's IR node (see {IR})
      attr_reader :node
      # @return [Symbol] the key casing of the model classes inside the type ({Casing::STYLES})
      attr_reader :casing

      # @param type [Object, Field] a field type, or a built Field (then without keywords)
      # @param mode [Symbol] `:lax` (default) or `:strict`
      # @param casing [Symbol] one of {Casing::STYLES} (`:declared`, the default: the declared names)
      # @param constraints [Hash] the type's keywords, as `Field` takes them
      # @raise [DefinitionError] for a mistake in the type, and for a keyword that belongs to a field
      def self.[](type, mode: :lax, casing: :declared, **constraints) = new(type, mode: mode, casing: casing, **constraints)

      def initialize(type, mode: :lax, casing: :declared, **constraints)
        Config.check({ mode: mode })
        if type.is_a?(Field)
          raise ArgumentError, "a built Field takes no keywords, got #{constraints.keys.map { |k| "#{k}:" }.join(', ')}" unless constraints.empty?
        else
          misplaced = constraints.keys & OF_A_FIELD
          raise DefinitionError, "#{type.inspect}: #{misplaced.first}: belongs to Field; a TypeAdapter describes a type" unless misplaced.empty?

          type = Field.new(type, **constraints)
        end
        prepare(node_of(type), mode, casing)
      end

      # @param casing [Symbol] one of {Casing::STYLES}
      # @return [TypeAdapter] the same type, its model classes in `casing` (self when it is this one's)
      def with_casing(casing)
        return self if casing == @casing

        self.class.allocate.tap { |adapter| adapter.send(:prepare, @node, @mode, casing, json: @json) }
      end

      # The same type for what JSON.parse returned, read as `validate_json` reads a field of it: text is a Time or a
      # Date, and any map's key, in strict classes too. For a framework that parses the JSON itself.
      # @api private
      # @return [TypeAdapter] self when there is no difference: in lax mode, without a model class
      def for_json
        return self if @json || (@mode == :lax && IR.classes(@node, members: true).empty?)

        self.class.allocate.tap { |adapter| adapter.send(:prepare, @node, @mode, @casing, json: true) }
      end

      # @param value [Object]
      # @return [Object, Failure] the validated value (frozen as a field stores it), or a Failure
      def validate(value) = @validator.validate(value)

      # @return [Object] the validated value
      # @raise [ValidationError]
      def validate!(value)
        result = validate(value)
        raise ValidationError.new(nil, result) if result.instance_of?(Failure)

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

      # An adapter had a class of its own once, and adornment-api 0.1 reads the mode through it
      # (`adapter.model.model_config.mode`). Both go when it no longer does.
      # @api private
      def model = self
      # @api private
      # @return [Config]
      def model_config = DEFAULT_CONFIG.with(mode: @mode)

      def inspect = "#<Adornment::Model::TypeAdapter #{@node[:kind]}#{" #{@casing}" unless @casing == :declared}>"

      private

      # @return [Hash] the field's type as an IR node
      def node_of(field)
        node = Frozen.copy(Schema::Nodes.finish(field.node, nil))
        validators = IR.nodes(node).flat_map { |each| each[:validators] }
        unless validators.empty?
          raise DefinitionError, "#{field.type.inspect}: validate: names a method of the class with the field, and a TypeAdapter has no class"
        end

        Schema::Unbounded.warn(node, "TypeAdapter", field.take_location)
        node
      end

      def prepare(node, mode, casing, json: false)
        raise ArgumentError, "casing #{Casing.problem(casing)}" if Casing.problem(casing)

        @node = node
        @mode = mode
        @casing = casing
        @json = json
        # Now, so that a mistake in one is raised here.
        classes = IR.classes(node, members: true).each { |klass| Compilation.compile(klass) }
        Casing.install(classes, casing)
        @validator = Engine.value_validator(node, mode: mode, casing: casing, json: json)
        freeze
      end
    end
  end
end

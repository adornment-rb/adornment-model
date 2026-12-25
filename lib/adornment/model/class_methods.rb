# frozen_string_literal: true

module Adornment
  module Model
    # Class methods of Model classes: reading the schema and the configuration, and compiling.
    # The validation entry points are {Compilation::Stubs} until the class compiles.
    module ClassMethods
      # @return [Hash] the compiled schema: plain frozen data, see {IR}
      def schema = __model_compile!.instance_variable_get(:@__model_schema)

      # @param mode [Symbol] `:input` (what `validate` accepts) or `:output` (what `to_h` gives)
      # @return [Hash] the class's JSON Schema, nested classes under `$defs` (see {JSONSchema})
      def json_schema(mode: :input) = JSONSchema.standalone(self, mode)

      # @param casing [Symbol] one of {Casing::STYLES}
      # @return [Casing::Variant] the class read and written in a key casing (`User.cased(:camel)`
      #   reads `{"fullName" => ...}`), compiled the first time it is asked for
      def cased(casing) = Casing.variant(self, casing)

      # @return [String] the generated source of the class's own key style (its line numbers are the
      #   backtraces')
      def __model_source = __model_compile!.instance_variable_get(:@__model_source)

      # @return [Config] the parent's configuration (or {DEFAULT_CONFIG}) with this class's own
      #   `Adornment::Model[...]` keys merged over it, read when asked (so at compilation)
      def model_config
        inherited = Model.model?(superclass) ? superclass.model_config : DEFAULT_CONFIG
        @__model_overrides ? inherited.with(**@__model_overrides) : inherited
      end

      # @api private
      # @return [Hash] the configuration keys this class itself set
      def model_overrides = @__model_overrides || {}.freeze

      # @api private
      # @return [String, nil] the description this class itself states (`Adornment::Model[description: ...]`)
      def model_description = @__model_description

      # @return [Boolean] whether the class is compiled (its fields are fixed)
      def model_compiled? = @__model_compiled == true

      # Compiles the class unless it is compiled already.
      # @return [self]
      # @raise [DefinitionError]
      def __model_compile! = Compilation.compile(self)

      # Compiles the class and the `validate_to_h` methods of it and of every class nested in it
      # (see {Compilation.compile_to_h}), so no call compiles anything later.
      # @api private
      # @return [self]
      def __model_compile_to_h! = Compilation.compile_to_h(self)

      # The same for `validate_attributes` and `validate_attributes_to_h` (see {Compilation.compile_attributes}).
      # @api private
      # @return [self]
      def __model_compile_attributes! = Compilation.compile_attributes(self)

      # The kind of type each shadowable name stands for, in {.[]}'s message.
      SHADOWED = { "List" => "list", "Optional" => "nullable", "Map" => "map", "Key" => "map key" }.freeze
      private_constant :SHADOWED

      # A model class takes no arguments: `Name[...]` in a declaration is a `List[...]`,
      # `Optional[...]`, `Map[...]` or `Key[...]` whose constant a class of this name shadows
      # (constant lookup checks the lexical scope first).
      # @raise [DefinitionError]
      def [](*)
        name = Module.instance_method(:name).bind_call(self) || inspect
        short = name.split("::").last
        model = SHADOWED.key?(short) ? short : "List"
        raise DefinitionError, "#{name}[...]: a model class takes no arguments; for a #{SHADOWED.fetch(model)} type, " \
                               "write Adornment::Model::#{model}[...] (#{name} shadows #{model} in this namespace)"
      end

      private

      # A subclass inherits the fields and the configuration; it gets its own stubs, so its first
      # use compiles its own methods.
      def inherited(subclass)
        super
        Compilation.install_stubs(subclass)
        Compilation.register(subclass)
      end
    end

    # Included into every Model class: the instance API, and the types visible in class bodies.
    module InstanceMethods
      Any = Model::Any
      AnyOf = Model::AnyOf
      Boolean = Model::Boolean
      List = Model::List
      Map = Model::Map
      Key = Model::Key
      Optional = Model::Optional
      Unset = Model::Unset

      # @return [false] (a {Failure} answers true)
      def failure? = false

      # The fields as plain data, as their classes declare them: a new
      # Hash of field name => value, nested DTOs as Hashes of *their declared class's* fields, lists
      # as new Arrays. A field declared `User` that holds an `Admin` dumps only `User`'s fields;
      # so does each item of a `[User]` list. Strings and other scalars are the frozen values.
      # @return [Hash{Symbol => Object}]
      def to_h = self.class.__model_dump(self)

      # The fields as they are written outside Ruby: {#to_h} with String keys, each field under its
      # `key:`, at every level (a fresh, unfrozen Hash). For another casing see {ClassMethods#cased}.
      # @return [Hash{String => Object}]
      def to_wire = self.class.__model_to_wire(self)

      # The fields as JSON text, under their names outside Ruby
      # ({#to_wire}): Times and Dates as ISO 8601 ({JSONOutput}). Arguments (a JSON generator's state) are ignored.
      # @return [String]
      def to_json(*) = JSONOutput.generate(Serializer.renames?(self.class) ? to_wire : to_h)

      # Same class and the same field values (nested DTOs compared with their own `==`).
      def ==(other) = other.instance_of?(self.class) && other.__model_values == __model_values
      # {#==} with the values compared by `eql?`, as {#hash} needs (`1 == 1.0`, but not `eql?`).
      def eql?(other) = other.instance_of?(self.class) && other.__model_values.eql?(__model_values)
      def hash = [self.class, *__model_values].hash

      # @return [String] `#<User id=1, name="Ada">` (nested values with their own `inspect`)
      def inspect
        pairs = self.class.schema[:fields].zip(__model_values).map { |f, value| "#{f[:name]}=#{value.inspect}" }
        "#<#{self.class.name || self.class.inspect}#{" #{pairs.join(', ')}" unless pairs.empty?}>"
      end
      alias to_s inspect

      protected

      # @return [Array] the field values in declaration order, as stored
      def __model_values = self.class.schema[:fields].map { |f| instance_variable_get(:"@#{f[:name]}") }
    end
  end
end

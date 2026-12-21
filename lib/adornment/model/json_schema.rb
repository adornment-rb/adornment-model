# frozen_string_literal: true

module Adornment
  module Model
    # JSON Schema (draft 2020-12) of Model classes and type nodes, read from the {IR} only: the
    # declaration that validates a value describes it.
    #
    # Two modes, as Pydantic's validation and serialization schemas:
    # - `:input`, what `validate` accepts: a field with a default is not required, and its literal
    #   default is documented when JSON can hold it; `additionalProperties: false` under
    #   `extra: :forbid`.
    # - `:output`, what `to_h` gives: every field is required.
    #
    # Nested classes are `$ref`s to definitions, so recursive classes terminate. Types map as
    # `List[...]` → `array`, `Map[...]` → `object` with `additionalProperties` (and `propertyNames`
    # for a constrained String key), `Optional[T]` → `type: [T, "null"]` for one plain type, else
    # `anyOf [T, null]`, `Any` → `{}`, Symbol → `string`. Constraints: `gt ge lt le` →
    # `exclusiveMinimum minimum exclusiveMaximum maximum`, `min_length max_length` → `minLength
    # maxLength`, `min_items max_items` → `minItems maxItems`, `min_entries max_entries` →
    # `minProperties maxProperties`, `in:` → `enum`, `pattern:` → its source ({.pattern}).
    #
    #   User.json_schema                 # standalone, nested classes under $defs
    #   User.json_schema(mode: :output)
    #
    #   generator = Adornment::Model::JSONSchema::Generator.new(prefix: "#/components/schemas/")
    #   generator.ref(User, :input) # => { "$ref" => "#/components/schemas/User" }
    #   generator.definitions       # => { "User" => {...}, "Address" => {...} }
    module JSONSchema
      DIALECT = "https://json-schema.org/draft/2020-12/schema"
      MODES = %i[input output].freeze

      # Scalar kind => JSON Schema type.
      TYPES = { integer: "integer", float: "number", string: "string", symbol: "string", boolean: "boolean" }.freeze
      # Time and Date read as ISO 8601 => their JSON Schema `format`.
      FORMATS = { time: "date-time", date: "date" }.freeze
      # Constraint => keyword (`in:` and `pattern:` are converted, see {Generator#node}).
      KEYWORDS = {
        gt: "exclusiveMinimum", ge: "minimum", lt: "exclusiveMaximum", le: "maximum",
        min_length: "minLength", max_length: "maxLength", min_items: "minItems", max_items: "maxItems",
        min_entries: "minProperties", max_entries: "maxProperties"
      }.freeze
      NULL = { "type" => "null" }.freeze
      # Keywords that null would fail, or that make a schema more than one plain type.
      UNION_KEYWORDS = %w[$ref enum const anyOf oneOf allOf not].freeze
      # Ruby's absolute anchors (after a backslash) => ECMA-262's.
      ANCHORS = { "A" => "^", "z" => "$", "Z" => "$" }.freeze

      class << self
        # The schema of one class, self-contained: nested classes under `$defs`, references to
        # the class itself `"#"`.
        # @param klass [Class] a Model class
        # @param mode [Symbol] `:input` or `:output`
        # @return [Hash] String keys
        def standalone(klass, mode)
          generator = Generator.new(prefix: "#/$defs/", root: [klass, mode])
          root = generator.object(klass, mode)
          defs = generator.definitions
          schema = { "$schema" => DIALECT }.merge(root)
          schema["$defs"] = defs.sort.to_h unless defs.empty?
          schema
        end

        # Default title of a field: "item_id" => "Item Id" (Pydantic's).
        # @return [String]
        def title(name) = name.to_s.downcase.gsub(/(?<![A-Za-z])[a-z]/, &:upcase).tr("_", " ")

        # A Ruby Regexp's source as an ECMA-262 pattern: the absolute anchors `\A` and `\z`
        # (outside character classes) become `^` and `$`, which mean the whole string in JSON
        # Schema; everything else is kept. No equivalence is claimed beyond the syntax both
        # engines read alike (literals, classes, groups, alternation, quantifiers, `\d \w \s`).
        # @param regexp [Regexp]
        # @return [String]
        def pattern(regexp)
          out = +""
          escaped = false
          in_class = false
          regexp.source.each_char do |char|
            if escaped
              anchor = ANCHORS[char] unless in_class
              out << (anchor || "\\#{char}")
              escaped = false
            elsif char == "\\"
              escaped = true
            else
              in_class = true if char == "["
              in_class = false if char == "]"
              out << char
            end
          end
          out
        end

        # @return [Boolean] whether `value` has a JSON form (finite numbers, String or Symbol keys,
        #   no container inside itself)
        def json_value?(value, path = nil)
          case value
          when nil, true, false, ::String, ::Integer, ::Symbol then true
          when ::Time, ::Date then Temporal.value?(value)
          when ::Float then value.finite?
          when ::Array, ::Hash
            path ||= {}.compare_by_identity
            return false if path.key?(value)

            path[value] = true
            ok = if ::Array === value
                   value.all? { |item| json_value?(item, path) }
                 else
                   value.all? { |key, item| (::String === key || ::Symbol === key) && json_value?(item, path) }
                 end
            path.delete(value)
            ok
          when InstanceMethods then json_value?(value.to_h, path)
          else false
          end
        end

        # @return [Object] `value` as JSON reads it back (String keys, Symbols as Strings, model
        #   instances as their `to_h`)
        def json(value) = JSON.parse(JSON.generate(plain(value)))

        private

        def plain(value)
          case value
          when InstanceMethods then plain(value.to_h)
          when ::Array then value.map { |item| plain(item) }
          when ::Hash then value.to_h { |key, item| [key, plain(item)] }
          when ::Time, ::Date then Temporal.value?(value) ? Temporal.iso(value) : value
          else value
          end
        end
      end

      # Builds schemas and collects the definitions of the classes they reference.
      class Generator
        # @param prefix [String] what `$ref`s start with ("#/$defs/", "#/components/schemas/")
        # @param namer [#call, nil] `(klass, mode) -> String`, a definition's name; by default the
        #   class name with `::` as `.` (anonymous classes: "Model1", "Model2", ...)
        # @param root [Array(Class, Symbol), nil] the class and mode referenced as `"#"`
        # @param casing [Symbol] the key casing ({Casing}) of every class this generator describes:
        #   properties under their keys in it, and String map keys documented in it (its
        #   `propertyNames` pattern, or a renamed `enum`). A generator with a casing other than
        #   `:declared` keeps definitions of its own: give it a namer whose names differ from
        #   another generator's.
        def initialize(prefix: "#/$defs/", namer: nil, root: nil, casing: :declared)
          raise ArgumentError, "casing #{Casing.problem(casing)}" if Casing.problem(casing)

          @prefix = prefix
          @namer = namer || method(:default_name)
          @root = root
          @casing = casing == :declared ? nil : casing
          @names = {}
          @definitions = {}
          @pending = []
          @anonymous = {}.compare_by_identity
        end

        # @param klass [Class] a Model class
        # @param mode [Symbol] `:input` or `:output`
        # @return [Hash] a `$ref` to the definition of `klass` in `mode` (built by {#definitions})
        def ref(klass, mode)
          check_mode!(mode)
          key = [klass, mode]
          return { "$ref" => "#" } if key == @root

          name = @names[key] ||= begin
            @pending << key
            @namer.call(klass, mode)
          end
          { "$ref" => "#{@prefix}#{name}" }
        end

        # @return [Hash{String => Hash}] every definition referenced so far, built until none is
        #   missing
        def definitions
          until @pending.empty?
            key = @pending.shift
            @definitions[@names.fetch(key)] = object(*key)
          end
          @definitions
        end

        # @param klass [Class] a Model class
        # @param mode [Symbol]
        # @return [Hash] the object schema of `klass`
        def object(klass, mode)
          check_mode!(mode)
          ir = klass.schema
          properties = {}
          required = []
          ir[:fields].each do |field|
            key = Casing.key(klass, field, @casing)
            properties[key] = property(field, mode)
            required << key if mode == :output ? !Unset.equal?(field[:default]) : field[:required]
          end
          schema = { "type" => "object", "title" => short_name(klass), "properties" => properties }
          schema["required"] = required unless required.empty?
          schema["additionalProperties"] = false if mode == :input && ir[:config][:extra] == :forbid
          schema
        end

        # One field: its type's schema, titled, with its literal default in `:input` mode.
        # @param field [Hash] an IR field
        # @return [Hash]
        def property(field, mode)
          schema = node(field[:type], mode).dup
          schema["title"] = JSONSchema.title(field[:name]) unless schema.key?("$ref")
          if mode == :input && field.key?(:default) && JSONSchema.json_value?(field[:default])
            default = field[:default]
            # A Time or Date default as the field reads it: in its first format.
            format = field[:type][:format]&.first
            schema["default"] = format && Temporal.value?(default) ? Temporal.write(default, format) : JSONSchema.json(default)
          end
          schema
        end

        # @param node [Hash] an IR type node (a field's `type`, or {TypeAdapter#node})
        # @param mode [Symbol]
        # @return [Hash]
        def node(node, mode)
          schema = bare(node, mode)
          node[:nullable] && node[:kind] != :any ? nullable(schema) : schema
        end

        # @return [String] the last segment of the class name
        def short_name(klass)
          name = Module.instance_method(:name).bind_call(klass)
          name ? name.split("::").last : anonymous_name(klass)
        end

        private

        def bare(node, mode)
          kind = node[:kind]
          schema = case kind
                   when :any then {}
                   when :dto then ref(node[:class], mode)
                   when :list then { "type" => "array", "items" => node(node[:item], mode) }
                   when :map then map(node, mode)
                   when :time, :date then return temporal(node, mode)
                   when :any_of then any_of(node, mode)
                   else { "type" => TYPES.fetch(kind) }
                   end
          node[:constraints].each { |option, value| constrain(schema, option, value) }
          schema
        end

        # A Time or a Date: ISO 8601 text is `format: date-time` / `date`. Other formats have no
        # JSON Schema `format`, so the schema names them and shows an example of each; `:unix` adds
        # numbers. Bounds (`ge: Date.new(2020)`) have no keyword for text, so they are not shown.
        # Output is always ISO 8601 ({JSONOutput}), whatever the field reads.
        def temporal(node, mode)
          kind = node[:kind]
          formats = node[:format] || Temporal::DEFAULT
          return { "type" => "string", "format" => FORMATS.fetch(kind) } if mode == :output || formats == Temporal::DEFAULT

          type = if formats == [:unix] then "number"
                 elsif formats.include?(:unix) then %w[string number]
                 else "string"
                 end
          { "type" => type, "description" => "#{kind == :time ? 'A time' : 'A date'} in the format #{Temporal.show(formats)}",
            "examples" => formats.map { |format| Temporal.example(kind, format) } }
        end

        # `type: ["string", "integer"]` when the members are plain types, else `anyOf`.
        def any_of(node, mode)
          members = node[:members].map { |member| node(member.node, mode) }
          return { "anyOf" => members } unless members.all? { |member| member.keys == ["type"] }

          { "type" => members.map { |member| member["type"] } }
        end

        def map(node, mode)
          schema = { "type" => "object", "additionalProperties" => node(node[:value], mode) }
          key = node[:key]
          unless key[:constraints].empty?
            names = { "type" => "string" }
            key[:constraints].each { |option, value| constrain(names, option, value) }
            schema["propertyNames"] = names
          end
          @casing ? cased_map(schema, key) : schema
        end

        # A map's schema with its String keys in the casing: a renamed `enum`, else the casing's
        # pattern when the keys have no constraint of their own (a `pattern:` of theirs applies to
        # the snake_case keys they are read into).
        def cased_map(schema, key)
          return schema unless %i[string symbol].include?(key[:kind])

          names = schema["propertyNames"]
          if names.nil?
            schema.merge("propertyNames" => { "type" => "string", "pattern" => Casing::PATTERNS.fetch(@casing) })
          elsif names["enum"]
            schema.merge("propertyNames" => names.merge("enum" => names["enum"].map { |each| Casing.write_key(each, @casing) }))
          else
            schema
          end
        end

        def constrain(schema, option, value)
          case option
          when :in then schema["enum"] = value.map { |member| ::Symbol === member ? member.name : member }
          when :pattern then schema["pattern"] = JSONSchema.pattern(value)
          else schema[KEYWORDS.fetch(option)] = value
          end
        end

        # `type: [T, "null"]` when the schema is plain types (its other keywords apply to that
        # type only, so null stays valid); `anyOf [schema, null]` for a `$ref`, an enum, a union.
        def nullable(schema)
          type = schema["type"]
          return schema.merge("type" => [*type, "null"]) if (::String === type || ::Array === type) && !schema.keys.intersect?(UNION_KEYWORDS)

          { "anyOf" => [schema, NULL] }
        end

        def check_mode!(mode)
          raise ArgumentError, "mode: must be :input or :output, got #{mode.inspect}" unless MODES.include?(mode)
        end

        def default_name(klass, _mode)
          name = Module.instance_method(:name).bind_call(klass)
          name ? name.gsub("::", ".") : anonymous_name(klass)
        end

        def anonymous_name(klass) = @anonymous[klass] ||= "Model#{@anonymous.size + 1}"
      end
    end
  end
end

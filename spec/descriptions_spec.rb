# frozen_string_literal: true

# `title:`, `description:`, `examples:` and `deprecated:` of a field, and the description of a class: they
# are in the JSON Schema and change nothing else.
RSpec.describe "Descriptions in JSON Schema" do
  let!(:address) do
    dto("Address", description: "Where a parcel goes.") do
      Field(String, description: "Five digits.")
      attr_reader :zip_code
    end
  end

  let(:user) do
    dto("User", description: "Someone with an *account*.") do
      Field(Integer, gt: 0, title: "User ID", description: "Given by us.", examples: [1, 42])
      attr_reader :id

      Field(String, default: "user", deprecated: true)
      attr_reader :role

      Field(Address, title: "Home", description: "The first one given.", examples: [{ zip_code: "79000" }], deprecated: true)
      attr_reader :home

      Field(Optional[Address], default: nil, description: "Where they work.")
      attr_reader :work

      Field(List[Address], description: "Newest first.", deprecated: false)
      attr_reader :past

      Field(Any, description: "Kept as sent.")
      attr_reader :extra
    end
  end

  let(:described) do
    { "id" => { "type" => "integer", "exclusiveMinimum" => 0, "title" => "User ID", "description" => "Given by us.", "examples" => [1, 42] },
      "role" => { "type" => "string", "title" => "Role", "deprecated" => true },
      "home" => { "$ref" => "#/$defs/Address", "title" => "Home", "description" => "The first one given.",
                  "examples" => [{ "zip_code" => "79000" }], "deprecated" => true },
      "work" => { "anyOf" => [{ "$ref" => "#/$defs/Address" }, { "type" => "null" }], "title" => "Work", "description" => "Where they work." },
      "past" => { "type" => "array", "items" => { "$ref" => "#/$defs/Address" }, "title" => "Past", "description" => "Newest first." },
      "extra" => { "title" => "Extra", "description" => "Kept as sent." } }
  end
  let(:address_definition) do
    { "type" => "object", "title" => "Address", "description" => "Where a parcel goes.",
      "properties" => { "zip_code" => { "type" => "string", "title" => "Zip Code", "description" => "Five digits." } }, "required" => ["zip_code"] }
  end

  def without_defaults(properties) = properties.transform_values { |property| property.except("default") }

  describe "the schema" do
    it "has them in both modes, a class's in its definition" do
      %i[input output].each do |mode|
        schema = user.json_schema(mode: mode)
        expect(schema["description"]).to eq("Someone with an *account*.")
        expect(without_defaults(schema["properties"])).to eq(described)
        expect(schema["$defs"]).to eq("Address" => address_definition)
      end
    end

    it "has them through a Generator with a prefix, a namer and a casing" do
      %i[input output].each do |mode|
        generator = Model::JSONSchema::Generator.new(prefix: "#/components/schemas/", namer: ->(klass, _) { "My#{klass.name}" }, casing: :camel)
        generator.ref(user, mode)
        definitions = generator.definitions
        expect(definitions.keys).to eq(%w[MyUser MyAddress])
        expect(definitions["MyUser"]).to include("title" => "User", "description" => "Someone with an *account*.")
        expect(definitions.dig("MyUser", "properties", "home"))
          .to eq(described["home"].merge("$ref" => "#/components/schemas/MyAddress"))
        expect(definitions["MyAddress"]).to eq(address_definition.merge("properties" => { "zipCode" => address_definition["properties"]["zip_code"] },
                                                                        "required" => ["zipCode"]))
      end
    end

    it "has them for a class in a casing" do
      schema = user.cased(:camel).json_schema
      expect(schema["description"]).to eq("Someone with an *account*.")
      expect(schema.dig("$defs", "Address", "properties", "zipCode", "description")).to eq("Five digits.")
    end

    it "describes a class that nests itself, and the field that does" do
      tree = dto("Tree", description: "A tree.") { Field(String); attr_reader :name }
      tree.class_eval { Field(Optional[tree], default: nil, description: "The one above."); attr_reader :parent }
      expect(tree.json_schema).to include("description" => "A tree.")
      expect(tree.json_schema.dig("properties", "parent")).to eq("anyOf" => [{ "$ref" => "#" }, { "type" => "null" }], "title" => "Parent",
                                                                 "description" => "The one above.", "default" => nil)
    end

    it "is as it was without them" do
      plain = dto("Plain") { Field(String); attr_reader :a; Field(Address); attr_reader :b }
      expect(plain.json_schema.except("$schema", "$defs"))
        .to eq("type" => "object", "title" => "Plain", "required" => %w[a b],
               "properties" => { "a" => { "type" => "string", "title" => "A" }, "b" => { "$ref" => "#/$defs/Address" } })
    end
  end

  describe "a Time or Date with a format:" do
    let(:generated) { { "type" => "number", "description" => "A time in the format Unix time", "examples" => [1_792_935_930], "title" => "At" } }

    it "replaces the generated description and the generated examples, each on its own" do
      schemas = [{}, { description: "When." }, { examples: [0] }, { description: "When.", examples: [0] }].map do |keywords|
        dto("At") { Field(Time, format: :unix, **keywords); attr_reader :at }.json_schema.dig("properties", "at")
      end
      expect(schemas).to eq([generated, generated.merge("description" => "When."), generated.merge("examples" => [0]),
                             generated.merge("description" => "When.", "examples" => [0])])
    end

    it "leaves examples out of the output, which is ISO 8601, wherever the type holds one" do
      stamp = dto("Stamp") { Field(Time, format: :unix, examples: [0], description: "When."); attr_reader :at }
      holder = dto("Holder") do
        Field(List[Optional[Date], format: "%d/%m/%Y"], examples: [["25/10/2026"]])
        attr_reader :days

        Field(Map[String, Stamp], examples: [{ "a" => { "at" => 0 } }])
        attr_reader :stamps

        Field(AnyOf[Integer, Stamp], examples: [{ "at" => 0 }])
        attr_reader :either

        Field(Time, examples: ["2026-10-25T10:00:00Z"])
        attr_reader :iso
      end
      expect(stamp.json_schema(mode: :output).dig("properties", "at"))
        .to eq("type" => "string", "format" => "date-time", "title" => "At", "description" => "When.")
      with_examples = %i[input output].map { |mode| holder.json_schema(mode: mode)["properties"].select { |_, property| property.key?("examples") }.keys }
      expect(with_examples).to eq([%w[days stamps either iso], %w[iso]])
    end

    it "ends at a class that nests itself" do
      node = dto("Node") { Field(Integer); attr_reader :n }
      node.class_eval { Field(List[node], examples: [[]]); attr_reader :nodes }
      expect(node.json_schema(mode: :output).dig("properties", "nodes", "examples")).to eq([[]])
    end
  end

  describe "examples" do
    it "are kept as JSON reads them: instances and Times written, names as Strings" do
      named = dto("Named") { Field(String, key: "full-name"); attr_reader :name }
      instance = named.new(name: "Ada")
      field = Model::Field.new(Any, examples: [instance, { at: Time.utc(2026, 10, 25), kinds: %i[a b] }, nil, 1.5])
      expect(field.documentation[:examples]).to eq([{ "full-name" => "Ada" }, { "at" => "2026-10-25T00:00:00Z", "kinds" => %w[a b] }, nil, 1.5])
    end

    it "are not checked against the type, and written as they are in every casing" do
      klass = dto("Loose") { Field(Address, examples: ["x", { "zip_code" => 1 }]); attr_reader :home }
      expect([klass, klass.cased(:camel)].map { |each| each.json_schema.dig("properties", "home", "examples") }).to all(eq(["x", { "zip_code" => 1 }]))
    end

    it "leave the caller's Array alone" do
      examples = [+"a", { "b" => +"c" }]
      Model::Field.new(Any, examples: examples)
      expect([examples, examples[0], examples[1], examples[1]["b"]]).to all(satisfy { |each| !each.frozen? })
    end
  end

  describe "what is refused" do
    def refused(message, line)
      raise_error(Model::DefinitionError) { |error| expect(error.message).to match(/\A#{Regexp.escape("#{__FILE__}:#{line}: ")}#{message}/) }
    end

    it "is a value of another kind, at the Field line" do
      cyclic = []
      cyclic << cyclic
      deep = 120.times.inject(1) { |inner, _| [inner] }
      { { title: 1 } => "title: must be a String, got 1",
        { title: nil } => "title: must be a String, got nil",
        { description: :text } => "description: must be a String, got :text",
        { description: "caf\xE9" } => 'description: must be valid UTF-8, got "caf\\\\xE9"',
        { examples: "a" } => 'examples: must be an Array of JSON values, got "a"',
        { examples: { a: 1 } } => "examples: must be an Array of JSON values, got ",
        { examples: [Object] } => "examples: must be an Array of JSON values, got \\[Object\\]",
        { examples: [Float::NAN] } => "examples: must be an Array of JSON values, got \\[NaN\\]",
        { examples: cyclic } => "examples: must be an Array of JSON values, got \\[\\[...\\]\\]",
        { examples: ["caf\xE9"] } => "examples: must be an Array of JSON values, got ",
        { examples: deep } => "examples: must be an Array of JSON values, got ",
        { deprecated: nil } => "deprecated: must be true or false, got nil",
        { deprecated: "yes" } => 'deprecated: must be true or false, got "yes"' }.each do |keywords, message|
        expect { dto { Field(String, **keywords) } }.to refused(message, __LINE__)
      end
    end

    it "is a misspelt keyword, with the one meant, whatever the type" do
      [String, Any, List[String], Address, Optional[Integer], Map[String, Any]].each do |type|
        expect { dto { Field(type, descripton: "a") } }.to refused("unknown keyword descripton:; did you mean description:\\?", __LINE__)
      end
    end

    it "is one inside a List, a Map or a Key: it belongs to the Field" do
      expect { dto { Field(List[String, description: "a"]) } }.to refused(/List\[String, description: "a"\]: description: belongs to Field/.source, __LINE__)
      expect { dto { Field(Map[String, Any, title: "a"]) } }.to refused(/Map\[String, .*Any, title: "a"\]: title: belongs to Field/.source, __LINE__)
      expect { dto { Field(Map[Key[String, examples: []], Integer]) } }.to refused(/Key\[String, examples: \[\]\]: examples: belongs to Field/.source, __LINE__)
      expect { dto { Field(List[List[Integer, deprecated: true]]) } }.to refused(/List\[Integer, deprecated: true\]: deprecated: belongs to Field/.source, __LINE__)
    end

    it "is one of a TypeAdapter, which describes a type; a built Field may have them" do
      expect { Model::TypeAdapter[Integer, description: "a"] }
        .to raise_error(Model::DefinitionError, "Integer: description: belongs to Field; a TypeAdapter describes a type")
      adapter = Model::TypeAdapter[Model::Field.new(Integer, gt: 0, title: "N", description: "a", examples: [1], deprecated: true)]
      expect(adapter.json_schema).to eq("type" => "integer", "exclusiveMinimum" => 0)
      expect(adapter.node).to eq(Model::TypeAdapter[Integer, gt: 0].node)
    end

    it "is a class's description that is not text, at the include" do
      expect { Model[description: 1] }.to raise_error(ArgumentError, "description: must be a String, got 1")
      expect { Model[description: nil] }.to raise_error(ArgumentError, "description: must be a String, got nil")
      expect { Model[description: "caf\xE9"] }.to raise_error(ArgumentError, 'description: must be valid UTF-8, got "caf\xE9"')
      expect { Model[descripton: "a"] }.to raise_error(ArgumentError, /unknown Model configuration descripton: \(known: .*description:/)
    end
  end

  describe "a Field" do
    it "answers what it was given, and holds nothing about the rest" do
      field = Model::Field.new(Integer, gt: 0, title: "N", description: "a", examples: [1], deprecated: true)
      expect(field.documentation).to eq(title: "N", description: "a", examples: [1], deprecated: true).and be_frozen
      expect(field.constraints).to eq(gt: 0)

      bare = Model::Field.new(Integer, gt: 0)
      expect(bare.documentation).to eq({})
      expect(bare.instance_variables).to eq(%i[@type @constraints])
      expect(Model::Field.new(Integer, deprecated: false).documentation).to eq(deprecated: false)
    end

    # What adornment-api's parameters do: a subclass with options of the same names.
    it "leaves a subclass's own options of these names to it" do
      parameter = Class.new(Model::Field) do
        attr_reader :description

        def initialize(type, description: nil, **)
          super(type, **)
          @description = "mine: #{description}" if description
        end

        def given?(option) = instance_variable_defined?(:"@#{option}")
      end
      expect(%i[title description examples deprecated].map { |option| parameter.new(Integer).given?(option) }).to all(be(false))
      expect(parameter.new(Integer, description: "a").description).to eq("mine: a")
    end
  end

  describe "inheritance" do
    let(:admin) { stub_const("Admin", Class.new(user)) }

    it "keeps an inherited field's text, and replaces all of it with the field" do
      admin.class_eval { Field(Integer, examples: [7]); attr_reader :id }
      properties = admin.json_schema["properties"]
      expect(properties["id"]).to eq("type" => "integer", "title" => "Id", "examples" => [7])
      expect(properties["home"]).to eq(described["home"])
      expect(user.json_schema.dig("properties", "id")).to eq(described["id"])
    end

    it "gives a subclass no description but its own" do
      expect(admin.json_schema.key?("description")).to be(false)
      described = stub_const("Described", Class.new(user) { include Adornment::Model[description: "An admin."] })
      expect(described.json_schema["description"]).to eq("An admin.")
      configured = stub_const("Configured", Class.new(user) { include Adornment::Model[extra: :forbid] })
      expect(configured.json_schema.key?("description")).to be(false)
    end

    it "keeps the last of a class's own, and the configuration beside it" do
      klass = dto("Twice", mode: :strict, description: "First.") { include Adornment::Model[extra: :forbid] }
      expect(klass.model_config).to have_attributes(mode: :strict, extra: :forbid)
      klass.include(Model[description: "Second."])
      expect(klass.json_schema["description"]).to eq("Second.")
      expect { klass.include(Model[description: "Third."]) }.to raise_error(Model::DefinitionError, /already compiled/)
    end
  end

  it "writes the module as it was given" do
    expect(Model[mode: :strict, description: "A user."].inspect).to eq('Adornment::Model[mode: :strict, description: "A user."]')
    expect(Model[mode: :strict].inspect).to eq("Adornment::Model[mode: :strict]")
    expect(Model[mode: :strict, description: "A user."].overrides).to eq(mode: :strict)
  end

  describe "the IR" do
    it "has them on the field and on the class, only when declared, frozen plain data" do
      ir = user.schema
      fields = ir[:fields].to_h { |field| [field[:name], field.slice(:title, :description, :examples, :deprecated)] }
      expect(ir[:description]).to eq("Someone with an *account*.")
      expect(fields).to eq(id: { title: "User ID", description: "Given by us.", examples: [1, 42] }, role: { deprecated: true },
                           home: { title: "Home", description: "The first one given.", examples: [{ "zip_code" => "79000" }], deprecated: true },
                           work: { description: "Where they work." }, past: { description: "Newest first.", deprecated: false },
                           extra: { description: "Kept as sent." })
      expect([ir[:description], *fields.values.flat_map(&:values)]).to all(satisfy { |value| Ractor.shareable?(value) })
      expect(dto("Bare") { Field(Integer); attr_reader :a }.schema).not_to have_key(:description)
    end

    it "is otherwise the one of the same class without them" do
      bare = dto("Bare", mode: :strict) { Field(List[Integer, gt: 0], max_items: 3); attr_reader :a }
      text = dto("Bare", mode: :strict, description: "A.") { Field(List[Integer, gt: 0], max_items: 3, title: "T", description: "D", examples: [[1]], deprecated: true); attr_reader :a }
      fields = [bare, text].map { |klass| klass.schema[:fields].map { |field| field.except(:location, :title, :description, :examples, :deprecated) } }
      expect(fields[1]).to eq(fields[0])
      expect(text.schema.except(:fields, :description)).to eq(bare.schema.except(:fields))
    end
  end

  # One class with every keyword on every field, and the same one without.
  def pair(engine)
    keywords = { title: "T", description: "D \"quoted\" \#{code}\nnext", examples: [1], deprecated: true }
    [{}, keywords].map do |given|
      dto("Pair", engine: engine, **given.slice(:description)) do
        Field(Integer, gt: 0, **given)
        attr_reader :id

        Field(Optional[Address], default: nil, **given)
        attr_reader :home

        Field(List[String, min_length: 1], default: [], **given)
        attr_reader :tags

        Field(Map[String, Any], default: -> { {} }, **given)
        attr_reader :more

        Field(Time, format: :unix, default: Time.at(0), **given)
        attr_reader :at
      end
    end
  end

  it "changes no generated method of the default engine" do
    bare, text = pair(:codegen)
    expect(Golden.source(text)).to eq(Golden.source(bare))
    expect(text.__model_source).to eq(bare.__model_source)
  end

  it "changes no generated method of the rules engine" do
    bare, text = pair(:rules).map { |klass| Golden.rules_source(klass, klass.schema, Golden::RULES_METHODS) }
    expect(text).to eq(bare)
  end

  Model::Engine::ENGINES.each_key do |engine|
    it "changes no result of #{engine}, and nothing an instance holds" do
      inputs = [{ "id" => "7", "home" => { "zip_code" => "1" }, "tags" => %w[a], "more" => { "k" => [1] }, "at" => 5 }, { "id" => 1 },
                { "id" => 0, "home" => {}, "tags" => [""], "at" => "x" }, {}]
      bare, text = pair(engine).map do |klass|
        inputs.map do |input|
          result = klass.validate(input)
          result.failure? ? result.errors.map(&:to_h) : [result.to_h, result.to_json, result.instance_variables]
        end
      end
      expect(text).to eq(bare)
    end
  end
end

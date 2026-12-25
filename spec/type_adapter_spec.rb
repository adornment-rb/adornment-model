# frozen_string_literal: true

# One type validated on its own: the checks, codes and messages of a field of that type.
RSpec.describe Adornment::Model::TypeAdapter do
  it "validates and coerces as a field does, keeping the stored value" do
    ids = described_class[List[Integer, gt: 0], max_items: 3]
    expect(ids.validate(%w[1 2])).to eq([1, 2]).and be_frozen
    expect(described_class[Optional[String]].validate(nil)).to be_nil
    text = +"abc"
    expect(described_class[String].validate(text)).to eq("abc").and be_frozen
    expect(text).not_to be_frozen
    expect(described_class[Integer, mode: :strict].validate("1")).to be_a(Model::Failure)
  end

  it "reports errors at paths relative to the value, each with its input" do
    failure = described_class[List[Integer, gt: 0]].validate(["0", "x", 3])
    expect(failure.errors.map(&:to_h)).to eq([
      { type: :greater_than, loc: [0], msg: "Input should be greater than 0", input: "0", ctx: { gt: 0 } },
      { type: :int_parsing, loc: [1], msg: "Input should be a valid integer, unable to parse string as an integer", input: "x" }
    ])
    expect(described_class[Integer].validate("abc").errors.map(&:to_h))
      .to eq([{ type: :int_parsing, loc: [], msg: "Input should be a valid integer, unable to parse string as an integer", input: "abc" }])
  end

  it "reads nested model errors' inputs through the model's fields" do
    point = dto("Point", extra: :forbid) do
      Field(Integer)
      attr_reader :x
    end
    failure = described_class[List[point]].validate([{ "x" => 1 }, { "x" => "a", "y" => 2 }, {}])
    expect(failure.errors.map { |e| [e.path, e.code, e.input] }).to eq([
      [[1, :x], :int_parsing, "a"], [[1, "y"], :extra_forbidden, 2], [[2, :x], :missing, {}]
    ])
    expect(failure.input).to eq([{ "x" => 1 }, { "x" => "a", "y" => 2 }, {}])
  end

  it "raises with validate! and describes the type" do
    adapter = described_class[Optional[List[String, min_length: 1]]]
    expect { adapter.validate!([""]) }.to raise_error(Model::ValidationError)
    expect(adapter.json_schema).to eq("type" => %w[array null], "items" => { "type" => "string", "minLength" => 1 })
    expect(adapter.node).to include(kind: :list, nullable: true)
    expect(adapter).to be_frozen
  end

  it "gives a self-contained schema for a type holding models, or leaves their definitions to a generator" do
    user = dto("User") do
      Field(String)
      attr_reader :name
    end
    adapter = described_class[List[user]]
    expect(adapter.json_schema).to eq("type" => "array", "items" => { "$ref" => "#/$defs/User" },
                                      "$defs" => { "User" => user.json_schema.except("$schema") })
    generator = Model::JSONSchema::Generator.new(prefix: "#/components/schemas/")
    expect(adapter.json_schema(generator)).to eq("type" => "array", "items" => { "$ref" => "#/components/schemas/User" })
    expect(generator.definitions.keys).to eq(["User"])
  end

  it "rejects what Field rejects, when it is built" do
    expect { described_class[[Integer]] }.to raise_error(Model::DefinitionError, /write a list as List\[Integer\]/)
    expect { described_class[Optional[Optional[String]]] }.to raise_error(Model::DefinitionError, /redundant/)
    expect { described_class[String, gt: 1] }.to raise_error(Model::DefinitionError, /gt: is not a constraint of String/)
  end

  it "takes the type and constraints of a built Field, not its default" do
    field = Model::Field.new(List[Integer], max_items: 2, default: [])
    adapter = described_class[field]
    expect(adapter.validate(%w[1 2])).to eq([1, 2])
    expect(adapter.validate([1, 2, 3]).errors.map(&:code)).to eq([:too_long])
    expect(adapter.validate(nil)).to be_a(Model::Failure)
    expect(adapter.json_schema).to eq("type" => "array", "items" => { "type" => "integer" }, "maxItems" => 2)
    expect { described_class[field, max_items: 1] }.to raise_error(ArgumentError, /a built Field takes no keywords/)
  end

  it "keeps no declaration entry for a built Field it is given" do
    field = Model::Field.new(Integer, gt: 0)
    expect(Model::Field::DECLARED_AT).to have_key(field)
    described_class[field]
    expect(Model::Field::DECLARED_AT).not_to have_key(field)
  end

  it "lets a Field subclass built elsewhere keep no location and name its user's line" do
    built_elsewhere = Class.new(Model::Field) do
      def self.attaches? = false
      def self.own_frames = Regexp.union(Model::Field::OWN_FRAMES, /\A#{Regexp.escape(__FILE__)}\z/o)
      def self.build(...) = new(...) # a constructor of its own, in this file
    end
    stub_const("BuiltElsewhere", built_elsewhere)
    expect(Model::Field::DECLARED_AT.keys).not_to include(built_elsewhere.build(Integer))
    expect { eval("BuiltElsewhere.build(String, gt: 1)", binding, "user.rb", 7) } # rubocop:disable Security/Eval
      .to raise_error(Model::DefinitionError, /\Auser\.rb:7: gt: is not a constraint of String/)
  end

  it "makes no class: only the model classes inside the type are compiled, and at once" do
    broken = dto("AdapterBroken") { Field(Integer); attr_reader :a; Validates(:b); def self.x(value) = value }
    before = Model.classes # held, so that none of them is collected meanwhile
    adapter = described_class[Map[String, Optional[List[Integer]]]]
    expect(adapter.validate("a" => [1, nil], "b" => nil).errors.map(&:path)).to eq([["a", 1]])
    expect(Model.classes - before).to eq([])
    expect { described_class[List[AnyOf[Integer, broken]]] }.to raise_error(Model::DefinitionError, /AdapterBroken has no field b/)
  end

  it "raises with validate! for no class" do
    expect { described_class[Integer].validate!("x") }.to raise_error(Model::ValidationError, /\ADTO is invalid: \(input\): /) { |e| expect(e.dto).to be_nil }
  end

  it "refuses validate: in the type, a method of a class it does not have" do
    expect { described_class[List[String, validate: :up]] }.to raise_error(Model::DefinitionError, /validate: names a method of the class/)
    expect { described_class[Map[Key[String, validate: :up], Integer]] }.to raise_error(Model::DefinitionError, /a TypeAdapter has no class/)
  end

  it "warns for a pattern with no timeout at the line it is written on" do
    line = __LINE__ + 1
    expect { described_class[List[String, pattern: /\A(a|a)*\1\z/]] }
      .to output(/\A\S*type_adapter_spec\.rb:#{line}: warning: TypeAdapter \(each item\): pattern /).to_stderr
  end

  it "is made by the default engine, or by the plain one when that has no value validators" do
    default = Model.default_engine
    Model.default_engine = :plain
    expect(described_class[Integer].instance_variable_get(:@validator)).to be_a(Model::Engines::Plain::ValueValidator)
    stub_const("Adornment::Model::Engine::ENGINES", Model::Engine::ENGINES.merge(bare: -> { Module.new }))
    Model.default_engine = :bare
    adapter = described_class[Map[String, Integer], casing: :camel]
    expect(adapter.validate("firstOne" => "1")).to eq("first_one" => 1)
    point = dto("AdapterPoint", engine: :codegen) { Field(Integer); attr_reader :x_value }
    failure = described_class[List[point], casing: :camel].validate([{ "xValue" => "a" }])
    expect(failure.errors.map { |e| [e.path, e.input] }).to eq([[[0, :xValue], "a"]])
  ensure
    Model.default_engine = default
  end

  it "answers model.model_config.mode, as adornment-api 0.1 reads it" do
    expect([described_class[Integer], described_class[Integer, mode: :strict]].map { |adapter| adapter.model.model_config.mode }).to eq(%i[lax strict])
    expect { described_class[Integer, mode: :loose] }.to raise_error(ArgumentError, /mode: must be one of/)
  end

  it "leaves the declarations of a class body it is built in alone" do
    adapter = described_class
    klass = Class.new do
      include Adornment::Model[]

      Field Integer, gt: 0
      adapter[List[Integer]]
      attr_reader :id
    end

    expect(klass.validate({ "id" => 0 }).errors.map(&:code)).to eq([:greater_than])
  end

  it "refuses default: and key:, which a value outside a class has no use for" do
    expect { described_class[Integer, default: 1] }.to raise_error(Model::DefinitionError, "Integer: default: belongs to Field; a TypeAdapter describes a type")
    expect { described_class[Optional[Integer], default: nil] }.to raise_error(Model::DefinitionError, /: default: belongs to Field/)
    expect { described_class[List[String], key: "names", max_items: 1] }.to raise_error(Model::DefinitionError, /: key: belongs to Field/)
    expect(described_class[Model::Field.new(Integer, default: 1, key: "n")].validate("2")).to eq(2) # a built Field may have both
  end

  it "reads what JSON.parse returned as validate_json does, with for_json: the text of a Date and of a map's key in strict classes" do
    day = dto("AdapterDay", mode: :strict) { Field(Date); attr_reader :the_day; Field(Map[Integer, String], default: {}); attr_reader :seats }
    input = [{ "the_day" => "2026-10-25", "seats" => { "7" => "Ada" } }]
    adapter = described_class[List[day]]
    expect(adapter.validate(input).errors.map(&:code)).to eq(%i[date_type int_type])
    expect(adapter.for_json.validate(input).first).to have_attributes(the_day: Date.new(2026, 10, 25), seats: { 7 => "Ada" })
    expect(adapter.for_json.with_casing(:camel).validate([{ "theDay" => "2026-10-25" }]).first.the_day).to eq(Date.new(2026, 10, 25))
    expect(described_class[Date, mode: :strict].for_json.validate("2026-10-25")).to eq(Date.new(2026, 10, 25))
    expect(described_class[Integer, mode: :strict].for_json.validate("1")).to be_a(Model::Failure)
    [described_class[Date], adapter.for_json].each { |same| expect(same.for_json).to equal(same) } # no difference to make
  end

  it "reads a strict class inside an AnyOf from JSON with for_json too" do
    day = dto("AdapterAnyDay", mode: :strict) { Field(Date); attr_reader :on; Field(Float, default: 0.0); attr_reader :price }
    adapter = described_class[Model::AnyOf[Integer, day]]
    input = { "on" => "2026-10-25", "price" => 2 }
    expect(adapter.validate(input).errors.map(&:code)).to eq([:union_type])
    expect(adapter.for_json.validate(input)).to have_attributes(on: Date.new(2026, 10, 25), price: 2.0)
    expect(described_class[Model::AnyOf[Integer, Date]].validate("2026-10-25")).to eq(Date.new(2026, 10, 25))
  end
end

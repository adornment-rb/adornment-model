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

  it "compiles a built Field as it is, the same object as its class's field" do
    field = Model::Field.new(List[Integer], max_items: 2, default: [])
    adapter = described_class[field]
    expect(adapter.validate(%w[1 2])).to eq([1, 2])
    expect(adapter.validate([1, 2, 3]).errors.map(&:code)).to eq([:too_long])
    expect(Model::IR.declared(adapter.model)).to eq(value: [adapter.model, field])
    expect(adapter.json_schema).to eq("type" => "array", "items" => { "type" => "integer" }, "maxItems" => 2)
    expect { described_class[field, max_items: 1] }.to raise_error(ArgumentError, /a built Field takes no keywords/)
  end

  it "keeps no declaration entry for a built Field it compiles" do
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
end

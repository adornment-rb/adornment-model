# frozen_string_literal: true

require_relative "support/golden_fixtures"

# What every class gets from the model whichever engine compiled it: __model_init, __model_dump,
# the validation entry points, and messages from the one table.
RSpec.describe "Model shared methods" do
  def fixture_classes
    GoldenFixtures::FIXTURES.flat_map { |_, build| GoldenFixtures::CONFIGS.flat_map { |config| build.call(config) } }
  end

  it "generates __model_init and __model_dump with nothing printed but names and indexes" do
    fixture_classes.each do |klass|
      klass.__model_compile!
      ir = klass.schema
      [Model::Shared::Initializer.source(ir), Model::Serializer::TO_H.source(klass, ir)].each do |source|
        expect(Model::Engines::Codegen::Compiler.safe_source?(source, [])).to be(true), source
      end
    end
  end

  it "builds the same instance shape and dump for every class" do
    nested = dto("Leaf") { Field(Integer); attr_reader :n }
    klass = dto("Tree") do
      Field(String)
      attr_reader :name
      Field(Optional[Leaf], default: nil)
      attr_reader :leaf
      Field(List[Leaf], default: -> { [] })
      attr_reader :leaves
      Field(List[Integer], default: -> { [] })
      attr_reader :numbers
    end
    tree = klass.validate("name" => "t", "leaf" => { "n" => 1 }, "leaves" => [{ "n" => 2 }], "numbers" => [3])
    expect(tree.instance_variables).to eq(%i[@name @leaf @leaves @numbers])
    expect(tree).to be_frozen
    expect(tree.to_h).to eq(name: "t", leaf: { n: 1 }, leaves: [{ n: 2 }], numbers: [3])
    expect(tree.to_h[:numbers]).not_to equal(tree.numbers)
    expect(nested.instance_method(:__model_init).owner).to eq(nested)
  end

  it "reserves the dump constant" do
    klass = dto("Clash") { Field(Integer); attr_reader :a }
    klass.const_set(:MODEL_DUMP, [])
    expect { klass.__model_compile! }.to raise_error(Model::DefinitionError, "Clash defines MODEL_DUMP; Model classes reserve constants starting with MODEL_")
  end

  it "binds validate and validate_json to the class's key style" do
    sym = dto("Sym", keys: :symbol) { Field(Integer); attr_reader :a }
    str = dto("Str") { Field(Integer); attr_reader :a }
    expect(sym.validate(a: 1).a).to eq(1)
    expect(sym.validate_json('{"a": 2}').a).to eq(2)
    expect(str.validate("a" => 3).a).to eq(3)
    expect(str.validate_json('{"a": 4}').a).to eq(4)
    expect(sym.method(:validate).original_name).to eq(:__model_validate_sym)
    expect { sym.validate_json!('{"a": "x"}') }.to raise_error(Model::ValidationError, /a: Input should be a valid integer, unable to parse/)
    expect(sym.validate_json("[").errors.map(&:code)).to eq([:json_invalid])
    expect(sym.validate_json(1).nodes).to equal(Model::JSONInput::NOT_STRING)
  end

  it "shows a constraint as declared, from the IR's shown:" do
    klass = dto { Field(String, in: %w[b a]); attr_reader :s }
    expect(klass.schema[:fields].first[:type][:constraints][:in]).to eq(Set["b", "a"])
    expect(klass.schema[:fields].first[:type][:shown][:in]).to eq("'b' or 'a'")
    expect(klass.validate("s" => "z").errors.first.message).to eq("Input should be 'b' or 'a'")
    expect(klass.validate("s" => "z").errors.first.ctx).to eq(expected: "'b' or 'a'")
  end
  
  it "rejects an in: member listed twice, at the Field line" do
    line = __LINE__ + 1
    expect { dto { Field(String, in: %w[a b a]); attr_reader :s } }
      .to raise_error(Model::DefinitionError, /\A#{Regexp.escape(__FILE__)}:#{line}: in: lists "a" more than once\z/)
    line = __LINE__ + 1
    expect { dto { Field(List[Float, in: [1.5, 2.0, 1.5, 2.0]]); attr_reader :f } }
      .to raise_error(Model::DefinitionError, /:#{line}: in: lists 1.5, 2.0 more than once\z/)
    expect(dto { Field(Integer, in: Set[1, 2]); attr_reader :i }.validate("i" => 2).i).to eq(2)
  end

  it "keeps the wording of every error" do
    klass = dto("Worded", extra: :forbid) do
      Field(Integer, gt: 1) ; attr_reader :gt
      Field(Integer, ge: 1) ; attr_reader :ge
      Field(Integer, lt: 1) ; attr_reader :lt
      Field(Integer, le: 1) ; attr_reader :le
      Field(String, min_length: 2) ; attr_reader :min_length
      Field(String, max_length: 1) ; attr_reader :max_length
      Field(String, pattern: /\A\d+\z/) ; attr_reader :pattern
      Field(Symbol, in: %i[a b]) ; attr_reader :in
      Field(List[Integer], min_items: 2) ; attr_reader :min_items
      Field(List[Integer], max_items: 1) ; attr_reader :max_items
      Field(Float) ; attr_reader :finite
      Field(String) ; attr_reader :text
      Field(Model::Boolean) ; attr_reader :bool
      Field(Integer) ; attr_reader :missing
    end
    input = { "gt" => 1, "ge" => 0, "lt" => 1, "le" => 2, "min_length" => "a", "max_length" => "ab", "pattern" => "x",
              "in" => :c, "min_items" => [1], "max_items" => [1, 2], "finite" => Float::INFINITY, "text" => [1],
              "bool" => "maybe", "other" => 1 }
    expect(klass.validate(input).messages).to eq(
      ["gt: Input should be greater than 1", "ge: Input should be greater than or equal to 1", "lt: Input should be less than 1",
       "le: Input should be less than or equal to 1", "min_length: String should have at least 2 characters",
       "max_length: String should have at most 1 character", %q(pattern: String should match pattern '\A\d+\z'),
       "in: Input should be :a or :b", "min_items: List should have at least 2 items after validation",
       "max_items: List should have at most 1 item after validation", "finite: Input should be a finite number",
       "text: Input should be a valid string", "bool: Input should be a valid boolean, unable to interpret input",
       "missing: Field required", "other: Extra inputs are not permitted"]
    )
    expect(klass.validate("x").messages).to eq(["(input): Input should be a valid dictionary"])
    expect(klass.validate_json("nope").messages).to eq(["(input): Invalid JSON"])
    expect(klass.validate_json(nil).messages).to eq(["(input): JSON input should be a string"])
    expect(dto { Field(String); attr_reader :s }.validate("s" => +"\xFF").messages)
      .to eq(["s: Input should be a valid string, unable to parse raw data as a unicode string"])
    expect(dto { Field(Integer); attr_reader :i }.validate("i" => "x").messages).to eq(["i: Input should be a valid integer, unable to parse string as an integer"])
  end

  it "reports every code from the one message table" do
    codes = Model::Messages::TEXT.keys
    expect(Model::Messages::CONSTRAINT_CODES.keys).to match_array(Model::Constraints::OPTIONS.keys)
    expect(Model::Messages::CONSTRAINT_CODES.values - codes).to be_empty
    expect(Model::Messages::TYPE_CODES.values + Model::Messages::COERCED_TYPE_CODES.values.flatten - codes).to be_empty
    expect(codes).to include(:missing, :extra_forbidden, :string_unicode, :finite_number, :pattern_timeout, :depth_exceeded,
                             :json_invalid, :json_type, :model_type, :validator_error)
    expect(Model::Messages::TYPES.keys).to match_array(Model::Constraints::KINDS.keys)
    expect(Model::Messages.message(:greater_than, { gt: 0 })).to eq("Input should be greater than 0").and be_frozen
    expect(Model::Messages.message(:missing)).to eq("Field required").and be_frozen
  end

  # A stack that overflows inside `hash` or `==` may end the process (README, "max_depth:"), so the default must fit.
  it "hashes, compares and inspects a nested instance within a Fiber's stack: 64 lists of maps deep, `hash` 210 fields" do
    in_maps = dto("SharedInMaps") { Field(Optional[List[Map[String, SharedInMaps]]], default: nil); attr_reader :inner }
    nested = 64.times.reduce({}) { |inner, _| { "inner" => [{ "k" => inner }] } }
    one, same = Array.new(2) { in_maps.validate(nested) }
    expect(Fiber.new { [one.hash == same.hash, one == same, one.eql?(same), one.inspect.size] }.resume).to eq([true, true, true, one.inspect.size])

    in_fields = dto("SharedInFields", max_depth: 256) { Field(Optional[SharedInFields], default: nil); attr_reader :inner }
    deep = in_fields.validate(210.times.reduce({}) { |inner, _| { "inner" => inner } })
    expect(Fiber.new { deep.hash }.resume).to eq(deep.hash)
  end
end

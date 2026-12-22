# frozen_string_literal: true

# What the code generator leaves for later: a class gets the validators of its own key style when it
# compiles, and every other part ({Part}) on the first call of one of its methods.
RSpec.describe Adornment::Model::Engines::Codegen::Part do
  def generated(klass) = Model::Engines::Codegen::Compiler.generated(klass).keys

  let!(:leaf) { dto("PartLeaf") { Field(Integer); attr_reader :n } }
  let!(:tree) do
    dto("PartTree") do
      Field(PartLeaf)
      attr_reader :leaf
      Field(Optional[self], default: nil)
      attr_reader :next
    end
  end

  it "names every part's methods and table differently" do
    parts = described_class::ALL.values
    expect(parts.size).to eq(6 + (3 * Model::Casing::RENAMING.size))
    expect(parts.flat_map { |part| part.validators.keys }.tally.values).to all(eq(1))
    expect(parts.map(&:table).tally.values).to all(eq(1))
    expect(parts.map(&:title).tally.values).to all(eq(1))
    expect(parts).to all(be_frozen)
    expect(parts.map(&:validators)).to all(be_frozen)
  end

  it "generates the validators of the other key style on their first call, in each class that is reached" do
    tree.validate("leaf" => { "n" => 1 })
    tree.validate_json('{"leaf":{"n":1}}')
    expect([tree, leaf].map { |klass| generated(klass) }).to eq([%i[str], %i[str]])
    expect(tree.constants(false) + tree.singleton_class.constants(false)).to eq([])
    source = tree.__model_source

    built = tree.new(leaf: { n: 1 }, next: { leaf: { n: 2 } })
    expect(built).to eq(tree.validate("leaf" => { "n" => 1 }, "next" => { "leaf" => { "n" => 2 } }))
    expect([tree, leaf].map { |klass| generated(klass) }).to eq([%i[str sym], %i[str sym]])
    expect(tree.__model_source).to equal(source)
    expect(tree.method(:__model_validate_sym).source_location.first).to eq("(adornment-model) PartTree validate (Symbol keys)")
    expect(tree.method(:validate).source_location.first).to eq("(adornment-model) PartTree")
  end

  it "generates String keys on first use for a class with keys: :symbol" do
    symbols = dto("PartSymbols", keys: :symbol) { Field(Integer); attr_reader :n }
    outer = dto("PartOuter") { Field(PartSymbols); attr_reader :inner }
    expect(symbols.validate(n: 1)).to eq(symbols.new(n: 1))
    expect(symbols.validate_json('{"n":1}').n).to eq(1)
    expect(generated(symbols)).to eq(%i[sym])
    expect(symbols.__model_source).to include("input[:n]")
    expect(outer.validate("inner" => { "n" => "2" }).inner.n).to eq(2)
    expect(outer.validate("inner" => { "n" => "x" }).errors.map { |e| [e.path, e.code] }).to eq([[%i[inner n], :int_parsing]])
    expect([generated(symbols), generated(outer)]).to eq([%i[sym str], %i[str]])
    expect(symbols.__model_source).to include("input[:n]")
  end

  it "counts a recursive class's depth from the first call on" do
    input = (1..70).reduce({ leaf: { n: 1 } }) { |inner, _| { leaf: { n: 1 }, next: inner } }
    expect { tree.new(**input) }.to raise_error(Model::ValidationError, /nested/)
    twin = dto("PartTwin") { Field(Optional[self], default: nil); attr_reader :next }
    deep = (1..70).reduce({}) { |inner, _| { next: inner } }
    first, second = Array.new(2) { twin.new(**deep) rescue $!.message }
    expect(first).to eq(second)
  end

  it "keeps a subclass's own: calling one class generates nothing on the other" do
    child = Class.new(leaf) { Field(String); attr_reader :name }
    stub_const("PartChild", child)
    expect(child.new(n: 1, name: "a").name).to eq("a")
    expect([generated(child), generated(leaf)]).to eq([%i[str sym], %i[str]])
    expect(leaf.new(n: 1)).to be_an_instance_of(leaf)
    expect(child.new(n: 1, name: "a")).to be_an_instance_of(child)
  end

  it "generates a part once when many threads call it at the same time, and takes no lock after that" do
    allow(Model::Engines::Codegen::Compiler).to receive(:evaluate).and_call_original
    leaf.__model_compile!
    gate = Queue.new
    threads = Array.new(8) { |i| Thread.new { gate.pop; leaf.new(n: i).n } }
    8.times { gate << true }
    expect(threads.map(&:value)).to eq((0..7).to_a)
    expect(Model::Engines::Codegen::Compiler).to have_received(:evaluate).with(leaf, anything, anything, "validate (Symbol keys)").once
    allow(Model::Compilation::LOCK).to receive(:synchronize).and_call_original
    leaf.new(n: 1)
    expect(Model::Compilation::LOCK).not_to have_received(:synchronize)
  end

  it "raises on every call when a part cannot be generated, and leaves the rest working" do
    leaf.__model_compile!
    leaf.const_set(:MODEL_T_SYM, 1)
    2.times { expect { leaf.new(n: 1) }.to raise_error(Model::DefinitionError, "PartLeaf defines MODEL_T_SYM; DTO classes reserve constants starting with MODEL_") }
    expect(leaf.validate("n" => 1).n).to eq(1)
  end

  it "generates both key styles up front with compile_all!" do
    allow(Model).to receive(:classes).and_return([tree, leaf])
    expect(Model.compile_all!).to eq([tree, leaf])
    expect([tree, leaf].map { |klass| generated(klass) }).to eq([%i[str sym], %i[str sym]])
    plain = dto("PartPlain", engine: :plain) { Field(Integer); attr_reader :n }
    allow(Model).to receive(:classes).and_return([plain])
    expect(Model.compile_all!).to eq([plain])
  end

  it "leaves nothing for validate_to_h to generate after __model_compile_to_h!, whatever key styles are nested" do
    symbols = dto("PartMixed", keys: :symbol) do
      Field(Any)
      attr_reader :any
      Field(PartLeaf)
      attr_reader :leaf
    end
    outer = dto("PartMixedOuter") { Field(List[PartMixed]); attr_reader :items }
    outer.__model_compile_to_h!
    allow(Model::Compilation::LOCK).to receive(:synchronize).and_call_original
    expect(outer.validate_to_h("items" => [{ "any" => [1], "leaf" => { "n" => 1 } }])).to eq(items: [{ any: [1], leaf: { n: 1 } }])
    expect(Model::Compilation::LOCK).not_to have_received(:synchronize)
    expect(generated(symbols)).to match_array(%i[sym str to_h_str])
  end

  it "evaluates generated code outside any singleton class, where Ruby caches constants for every caller" do
    Model::Engines::Codegen::Compiler.evaluate(leaf, "def self.nesting = ::Module.nesting", [], "nesting")
    expect(leaf.nesting.first).to equal(leaf)
    expect(leaf.nesting.select(&:singleton_class?)).to eq([])
  end

  it "warns about nothing with ruby -w" do
    klass = nil
    expect do
      saved = $VERBOSE
      $VERBOSE = true
      klass = dto("PartQuiet") { Field(Integer); attr_reader :a_b }
      klass.new(a_b: 1)
      klass.validate_to_h("a_b" => 1)
      klass.cased(:camel).validate_to_wire("a_b" => 1)
    ensure
      $VERBOSE = saved
    end.not_to output.to_stderr
    expect(generated(klass)).to eq(%i[str sym to_h_str casing_camel wire_camel])
  end

  it "leaves nothing for validate_attributes* to generate after __model_compile_attributes! and compile_attributes!" do
    outer = dto("PartAttributes") { Field(List[PartLeaf]); attr_reader :leaves; Field(Any, default: nil); attr_reader :any }
    expect(outer.__model_compile_attributes!).to equal(outer)
    variant = outer.cased(:camel)
    expect(variant.compile_attributes!).to equal(variant)
    declared = outer.cased(:declared).compile_attributes!
    allow(Model::Compilation::LOCK).to receive(:synchronize).and_call_original
    input = { leaves: [{ n: 1 }], any: 2 }
    expect(outer.validate_attributes(input).to_h).to eq(outer.validate_attributes_to_h(input))
    expect(variant.validate_attributes_to_wire(input)).to eq("leaves" => [{ "n" => 1 }], "any" => 2)
    expect(declared.validate_attributes_to_wire(input)).to eq("leaves" => [{ "n" => 1 }], "any" => 2)
    expect(Model::Compilation::LOCK).not_to have_received(:synchronize)
    expect([outer, leaf].map { |klass| generated(klass) }).to eq([%i[str attributes attributes_to_h casing_camel attributes_wire_camel]] * 2)
  end
end

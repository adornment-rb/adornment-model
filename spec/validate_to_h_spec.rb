# frozen_string_literal: true

# `validate_to_h`: `validate(input)` then `to_h`, in one call. spec/conformance/validate_to_h_spec.rb
# compares the two on every conformance input; these are the cases that comparison skips or that
# only codegen's own dump methods have (no instance, the input's own objects kept), and engines
# mixed in one tree.
RSpec.describe "validate_to_h" do
  def item_class(engine: nil)
    dto("Item", **({ engine: engine } if engine).to_h) do
      Field Integer
      attr_reader :id

      Field String
      attr_reader :name

      Field List[String]
      attr_reader :tags
    end
  end

  let(:item) { item_class }
  let(:order) do
    item_class = item
    dto("Order", extra: :forbid) do
      Field List[item_class]
      attr_reader :items

      Field Optional[String]
      attr_reader :note
    end
  end
  let(:input) { { "items" => [{ "id" => 1, "name" => +"lamp", "tags" => [+"a"] }], "note" => nil } }

  it "returns to_h's Hash for valid input, and validate's Failure for invalid input" do
    expect(order.validate_to_h(input)).to eq(items: [{ id: 1, name: "lamp", tags: ["a"] }], note: nil)
    bad = { "items" => [{ "id" => "x" }], "extra" => 1 }
    expect(order.validate_to_h(bad)).to eq(order.validate(bad))
    expect(order.validate_to_h(bad).input).to equal(bad)
    expect(order.validate_to_h([])).to eq(order.validate([]))
  end

  it "compiles the class on first use" do
    expect(order).not_to be_model_compiled
    expect(order.validate_to_h(input)).to be_a(Hash)
    expect(order).to be_model_compiled
  end

  it "keeps the input's Strings and lists (codegen), never freezing them" do
    result = order.validate_to_h(input)
    dumped = result[:items].first
    expect(dumped[:name]).to equal(input["items"].first["name"])
    expect(dumped[:tags]).to equal(input["items"].first["tags"])
    expect(input["items"].first["name"]).not_to be_frozen
    expect(input["items"].first["tags"]).not_to be_frozen
    expect(result).not_to be_frozen
    expect(result[:items]).not_to be_frozen
  end

  it "copies a list whose items it coerces, and an Array subclass" do
    lax = dto("Lax", mode: :lax) do
      Field List[Integer]
      attr_reader :ids
    end
    given = %w[1 2]
    expect(lax.validate_to_h("ids" => given)).to eq(ids: [1, 2])
    expect(given).to eq(%w[1 2])
    subclass = Class.new(Array)
    expect(CLASS_OF.bind_call(lax.validate_to_h("ids" => subclass[1])[:ids])).to eq(Array)
  end

  CLASS_OF = Kernel.instance_method(:class)

  it "dumps an instance given for a nested field by the declared class, a subclass's own fields left out" do
    special = Class.new(item) do
      Field Integer
      attr_reader :rank
    end
    given = special.new(id: 2, name: "desk", tags: [], rank: 1)
    expect(order.validate_to_h("items" => [given], "note" => nil)).to eq(items: [{ id: 2, name: "desk", tags: [] }], note: nil)
  end

  it "dumps defaults holding instances: a literal one and a factory's" do
    item_class = item
    lamp = item.new(id: 1, name: "lamp", tags: [])
    shelf = dto("Shelf") do
      Field item_class, default: lamp
      attr_reader :first

      Field List[item_class], default: -> { [lamp] }
      attr_reader :rest

      Field List[String], default: []
      attr_reader :labels
    end
    expected = { first: { id: 1, name: "lamp", tags: [] }, rest: [{ id: 1, name: "lamp", tags: [] }], labels: [] }
    expect(shelf.validate_to_h({})).to eq(expected)
    expect(shelf.validate({}).to_h).to eq(expected)
  end

  it "gives custom validators of lists and nested values what validate gives them: frozen lists and instances" do
    seen = []
    item_class = item
    checked = dto("Checked") do
      Field List[String]
      attr_reader :tags

      Field List[item_class, validate: :item_seen]
      attr_reader :items

      Validates(:tags)
      define_singleton_method(:tags_seen) { |value| (seen << [:tags, value.frozen?]) && value }

      define_singleton_method(:item_seen) { |value| (seen << [:item, value.class]) && value }
    end
    given = { "tags" => [+"a"], "items" => [{ "id" => 1, "name" => "x", "tags" => [] }] }
    expect(checked.validate_to_h(given)).to eq(checked.validate(given).to_h)
    expect(seen).to eq([[:tags, true], [:item, item]] * 2)
  end

  it "reads the class's key style" do
    sym = dto("Sym", keys: :symbol) do
      Field String
      attr_reader :name
    end
    expect(sym.validate_to_h(name: "a")).to eq(name: "a")
    expect(sym.validate_to_h("name" => "a")).to be_failure
  end

  it "counts depth in recursive classes as validate does" do
    node = dto("Node", max_depth: 3) do
      Field Optional[Node], default: nil
      attr_reader :child
    end
    deep = ->(n) { n.zero? ? {} : { "child" => deep.(n - 1) } }
    expect(node.validate_to_h(deep.(3))).to eq(node.validate(deep.(3)).to_h)
    expect(node.validate_to_h(deep.(5))).to eq(node.validate(deep.(5)))
  end

  %i[plain codegen].each do |inner|
    outer = inner == :plain ? :codegen : :plain
    it "nests a #{inner} class in a #{outer} class" do
      item_class = item_class(engine: inner)
      box = dto("Box", engine: outer) do
        Field List[item_class]
        attr_reader :items
      end
      expect(box.validate_to_h(input.except("note"))).to eq(items: [{ id: 1, name: "lamp", tags: ["a"] }])
      bad = { "items" => [{ "id" => "x", "name" => "a", "tags" => [] }] }
      expect(box.validate_to_h(bad)).to eq(box.validate(bad))
    end
  end

  it "generates the dump methods of a class and every class nested in it at once with __model_compile_to_h!" do
    item_class = item
    entry = dto("Entry") { Field(Map[String, List[item_class]]); attr_reader :by_tag }
    expect(entry.__model_compile_to_h!).to equal(entry)
    expect([entry, item].map { |k| k.method(:__model_validate_to_h_str).source_location.first })
      .to eq(["(adornment-model) Entry validate_to_h", "(adornment-model) Item validate_to_h"])
    plain = item_class(engine: :plain)
    expect(plain.__model_compile_to_h!.validate_to_h(input["items"].first)).to eq(id: 1, name: "lamp", tags: ["a"])
  end

  it "falls back to validate and __model_dump on an engine without its own (plain)" do
    plain = item_class(engine: :plain).__model_compile!
    item.__model_compile!
    expect(plain.method(:__model_validate_to_h_str).source_location.first).to include("validation")
    expect(item.method(:__model_validate_to_h_str).source_location.first).to eq("(adornment-model) Item validate_to_h stub")
  end

  it "generates codegen's dump methods on first use, each class its own, leaving the class's source as it was" do
    source = order.__model_source
    expect(order.instance_variable_defined?(:@__model_to_h_source)).to be(false)
    order.validate_to_h(input)
    expect(order.__model_source).to equal(source)
    expect([order, item].map { |k| k.method(:__model_validate_to_h_str).source_location.first }).to eq(["(adornment-model) Order validate_to_h",
                                                                                                         "(adornment-model) Item validate_to_h"])
    expect(order.method(:__model_validate_to_h_sym).source_location.first).to eq("(adornment-model) Order validate_to_h")
    special = Class.new(item) { Field(Integer); attr_reader :rank }
    expect(special.validate_to_h("id" => 1, "name" => "a", "tags" => [], "rank" => 2)).to eq(id: 1, name: "a", tags: [], rank: 2)
    expect(item.validate_to_h("id" => 1, "name" => "a", "tags" => [], "rank" => 2)).to eq(id: 1, name: "a", tags: [])
  end
end

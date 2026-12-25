# frozen_string_literal: true

# Allocation budgets of the generated code (GC.stat(:total_allocated_objects) deltas).
RSpec.describe "Model allocations" do
  let(:flat) do
    dto("Flat", mode: :lax, extra: :forbid) do
      Field(Integer, gt: 0)
      attr_reader :id

      Field(String, min_length: 1, max_length: 50)
      attr_reader :name

      Field(String, pattern: /@/)
      attr_reader :email

      Field(Integer, ge: 0, le: 150)
      attr_reader :age

      Field(Model::Boolean)
      attr_reader :active
    end
  end
  let(:input) { { "id" => 1, "name" => "Ada", "email" => "ada@example.com", "age" => 36, "active" => true }.freeze }

  it "allocates only the instance for a valid flat DTO with frozen strings (budget: 1)" do
    expect(allocations { flat.validate(input) }).to eq(1)
  end

  it "allocates only the instance for lax text that coerces to small values" do
    text = { "id" => "1", "name" => "Ada", "email" => "ada@example.com", "age" => "36", "active" => "true" }.freeze
    expect(allocations { flat.validate(text) }).to eq(1)
  end

  it "copies each mutable string once" do
    # Built strings, as a parser returns them (a `+"literal"` copy shares the literal's buffer,
    # and its `dup` costs one more object).
    mutable = input.merge("name" => "Ad" + "a", "email" => "ada@" + "example.com") # rubocop:disable Style/StringConcatenation
    expect(allocations { flat.validate(mutable) }).to eq(3)
  end

  it "allocates only the errors Hash and the Failure for invalid input, copying no strings" do
    invalid = { "id" => 0, "name" => "Ad" + "a", "email" => "x", "age" => 200, "active" => "maybe" }.freeze # rubocop:disable Style/StringConcatenation
    expect(allocations { flat.validate(invalid) }).to eq(2)
  end

  it "allocates only the instance when literal defaults and optional nils fill missing keys" do
    filled = dto("Filled") do
      Field(Integer, default: 3)
      attr_reader :a

      Field(String, default: "x")
      attr_reader :b

      Field(Optional[String], default: nil)
      attr_reader :c
    end
    with_nil = { "c" => nil }.freeze
    empty = {}.freeze
    expect(allocations { filled.validate(with_nil) }).to eq(1)
    expect(allocations { filled.validate(empty) }).to eq(1)
  end

  it "costs one copy for a factory that returns a mutable string, nothing more for a frozen one" do
    fresh = dto("Fresh") { Field(String, default: -> { String.new("x") }); attr_reader :s }
    frozen = dto("FrozenResult") { Field(String, default: -> { "x" }); attr_reader :s }
    empty = {}.freeze
    expect(allocations { fresh.validate(empty) }).to eq(3) # the factory's string, its frozen copy, the instance
    expect(allocations { frozen.validate(empty) }).to eq(1)
  end

  describe "nested DTOs" do
    let!(:geo) { dto("Geo") { Field(Float); attr_reader :lat } }
    let!(:address) { dto("Address") { Field(String); attr_reader :zip; Field(Geo); attr_reader :geo } }
    let!(:customer) { dto("Customer") { Field(String); attr_reader :name; Field(Address); attr_reader :address } }

    it "allocates only the three instances for valid three-level input with frozen strings" do
      input = { "name" => "Ada", "address" => { "zip" => "12345", "geo" => { "lat" => 1.5 }.freeze }.freeze }.freeze
      expect(allocations { customer.validate(input) }).to eq(3)
    end

    it "allocates one node per failing nested object, not per error or path" do
      input = { "name" => "Ada", "address" => { "zip" => 1, "geo" => { "lat" => "x" }.freeze }.freeze }.freeze
      # Geo: errors Array + Failure; Address: errors Array + Nested + Failure; Customer: the same
      expect(allocations { customer.validate(input) }).to eq(8)
    end
  end

  describe "lists" do
    let!(:item) { dto("Item") { Field(String); attr_reader :sku; Field(Integer); attr_reader :qty } }
    let!(:tags) { dto("Tags") { Field(List[String]); attr_reader :tags } }
    let!(:order) { dto("Order") { Field(List[Item]); attr_reader :items } }

    it "reuses a frozen list of frozen strings: only the instance" do
      input = { "tags" => %w[a b c].map(&:freeze).freeze }.freeze
      expect(allocations { tags.validate(input) }).to eq(1)
    end

    it "copies a mutable list of frozen strings once" do
      input = { "tags" => %w[a b c].map(&:freeze) }.freeze
      expect(allocations { tags.validate(input) }).to eq(2)
    end

    it "builds one list and one instance per nested item" do
      input = { "items" => Array.new(3) { { "sku" => "A", "qty" => 1 }.freeze }.freeze }.freeze
      expect(allocations { order.validate(input) }).to eq(1 + 1 + 3)
    end

    it "allocates per failing nested item its errors, Failure and node" do
      input = { "items" => Array.new(3) { { "sku" => 1, "qty" => 1 }.freeze }.freeze }.freeze
      # per item: errors Array + Failure + Nested; then the list, the order's errors Array and Failure
      expect(allocations { order.validate(input) }).to eq(3 * 3 + 1 + 2)
    end
  end

  # validate_to_h: to_h's Hashes and nothing else for valid input (validate + to_h builds the
  # instances, frozen String and list copies, and new lists on top).
  describe "validate_to_h" do
    let!(:item) { dto("Item") { Field(String); attr_reader :sku; Field(List[String]); attr_reader :tags } }
    let!(:order) { dto("Order") { Field(List[Item]); attr_reader :items; Field(Integer); attr_reader :total } }

    it "allocates only the Hash for a valid flat DTO, mutable strings included (validate + to_h: 4)" do
      mutable = input.merge("name" => "Ad" + "a", "email" => "ada@" + "example.com") # rubocop:disable Style/StringConcatenation
      expect(allocations { flat.validate_to_h(mutable) }).to eq(1)
      expect(allocations { flat.validate(mutable).to_h }).to eq(4)
    end

    it "allocates one Hash per item, the item list and the Hash for a nested list, keeping mutable lists and strings" do
      input = { "items" => Array.new(3) { { "sku" => "A" + "1", "tags" => %w[a b] } }, "total" => 3 } # rubocop:disable Style/StringConcatenation
      expect(allocations { order.validate_to_h(input) }).to eq(3 + 1 + 1)
      # per item: the instance, its sku copy, its tags copy, its Hash, its tags Array; then the
      # instance list, the instance, the Hash and the dumped list
      expect(allocations { order.validate(input).to_h }).to eq(3 * 5 + 4)
    end

    it "allocates for invalid input the errors and Failures validate does, without its list copies" do
      invalid = { "id" => 0, "name" => "Ad" + "a", "email" => "x", "age" => 200, "active" => "maybe" }.freeze # rubocop:disable Style/StringConcatenation
      expect(allocations { flat.validate_to_h(invalid) }).to eq(2)
      input = { "items" => Array.new(3) { { "sku" => 1, "tags" => [] }.freeze }.freeze, "total" => 3 }.freeze
      # per item: errors Array + Failure + Nested; then the list, the order's errors Array and Failure
      expect(allocations { order.validate_to_h(input) }).to eq(3 * 3 + 1 + 2)
      expect(allocations { order.validate(input) }).to eq(3 * 3 + 1 + 2 + 3) # + each item's tags copy
    end
  end

  # Why 1, not 0: a Failure keeps the input it failed on (Error#input reads it), so the one
  # Failure of a non-Hash input is built per call; its error nodes are still shared.
  it "allocates only the Failure for a non-Hash input" do
    expect(allocations { flat.validate(nil) }).to eq(1)
  end

  describe "validate_json failures" do
    # Why 1, not 0: the Failure keeps the source (Error#input); its nodes are shared.
    # Ruby 4.1 makes an object of its own for a `return` out of a method that has a `rescue`.
    def early_return
      return if true # rubocop:disable Lint/LiteralAsCondition
    rescue ArgumentError
      nil
    end

    it "allocates only the Failure for a source that is not a String" do
      expect(allocations { flat.validate_json(5) }).to eq(1 + allocations { early_return })
    end

    # The parser's own objects (its exception, its message; on json 2.x the keyword Hash of
    # `allow_duplicate_key: false`), then 4: the Failure, its nodes Array, the Error, and its ctx
    # Hash holding the parser's message (per document, so not prebuilt).
    it "allocates the parser's objects and 4 more for a source that is not JSON" do
      parse = Model::JSONInput::KEEPS_DUPLICATES ? -> { JSON.parse("{", allow_duplicate_key: false) } : -> { JSON.parse("{") }
      parser = allocations { parse.call rescue $!.message } # rubocop:disable Style/RescueModifier
      expect(allocations { flat.validate_json("{") }).to eq(parser + 4)
    end
  end

  # Reading an application object builds no Hash on the way: only what the caller gets.
  describe "validate_attributes" do
    it "allocates the result alone, from an object and from a Hash with Symbol keys" do
      dto("AllocItem") { Field(Integer); attr_reader :n }
      order = dto("AllocObject") { Field(String); attr_reader :name; Field(List[AllocItem]); attr_reader :items }
      row = Struct.new(:name, :items).new("a", Array.new(3) { Struct.new(:n).new(1) })
      [row, { name: "a", items: [{ n: 1 }, { n: 2 }, { n: 3 }] }].each do |input|
        expect(allocations { order.validate_attributes_to_h(input) }).to eq(1 + 3 + 1) # the Hashes and the list
        expect(allocations { order.validate_attributes(input) }).to eq(1 + 3 + 1) # the instances and the list
      end
    end
  end

  it "builds each error once when a Failure's errors are read, its path too in a nested class" do
    stub_const("Zip", dto { Field(Integer); attr_reader :code; Field(Integer); attr_reader :area })
    klass = dto("Placed") { Field(Integer); attr_reader :id; Field(Zip); attr_reader :zip }
    failure = klass.validate({ "id" => "x", "zip" => { "code" => "y", "area" => nil } }.freeze)
    expect(failure.errors.map { |error| [error.path, error.input] }).to eq([[[:id], "x"], [%i[zip code], "y"], [%i[zip area], nil]])
    outer, inner = [:zip], [:code]
    path = allocations { [*outer, *inner] } # two objects on Ruby 3.3
    expect(allocations { failure.errors }).to eq(1 + 3 + (2 * path)) # the list, three errors, two paths
  end
end

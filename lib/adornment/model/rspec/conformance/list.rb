# frozen_string_literal: true

# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: lists" do
    let!(:item) { dto("Item") { Field(String, pattern: /\A[A-Z]+\z/); attr_reader :sku; Field(Integer, gt: 0); attr_reader :qty } }
    let(:order) do
      dto("Order", extra: :forbid) do
        Field(List[String, max_length: 3], min_items: 1, max_items: 3)
        attr_reader :tags

        Field(List[Integer], default: [])
        attr_reader :nums

        Field(Optional[List[Item]], default: nil)
        attr_reader :items
      end
    end

    describe "scalar items" do
      it "validates each item, coercing in lax mode, into a frozen list" do
        result = order.validate("tags" => %w[a bb], "nums" => ["1", 2, 3.0])
        expect(result.tags).to eq(%w[a bb]).and be_frozen
        expect(result.nums).to eq([1, 2, 3]).and be_frozen
      end

      it "reports each failing item at its index" do
        result = order.validate("tags" => ["a", 1, "toolong"], "nums" => [1, "x"])
        expect(error_list(result)).to eq([[[:tags, 1], :string_type], [[:tags, 2], :string_too_long], [[:nums, 1], :int_parsing]])
        expect(result.messages).to include("tags.2: String should have at most 3 characters")
      end

      it "checks max_items and min_items before looking at any item" do
        expect(error_list(order.validate("tags" => [1, 2, 3, 4]))).to eq([[[:tags], :too_long]])
        expect(error_list(order.validate("tags" => []))).to eq([[[:tags], :too_short]])
        expect(order.validate("tags" => []).errors.first.message).to eq("List should have at least 1 item after validation")
        expect(error_list(order.validate("tags" => "a"))).to eq([[[:tags], :list_type]])
        expect(order.validate("tags" => "a").errors.first.message).to eq("Input should be a valid list")
      end

      it "reads an Array subclass's size with Array's own method" do
        lying = Class.new(Array) { def size = 0 }
        raising = Class.new(Array) { def size = raise("size called") }
        expect(error_list(order.validate("tags" => lying.new(%w[a b c d])))).to eq([[[:tags], :too_long]])
        expect(order.validate("tags" => raising.new(%w[a])).tags).to eq(%w[a]).and be_an_instance_of(Array)
      end

      it "takes exact types only in strict mode" do
        strict = dto("Strict", mode: :strict) { Field(List[Float]); attr_reader :f }
        expect(strict.validate("f" => [1.5]).f).to eq([1.5])
        expect(error_list(strict.validate("f" => [1, "2.5"]))).to eq([[[:f, 0], :float_type], [[:f, 1], :float_type]])
      end

      it "reuses a frozen list of frozen items, and never freezes the caller's list or strings" do
        frozen = %w[a b].map(&:freeze).freeze
        expect(order.validate("tags" => frozen).tags).to equal(frozen)

        mutable = [String.new("a"), "b"]
        tags = order.validate("tags" => mutable).tags
        expect(tags).to eq(%w[a b]).and be_frozen
        expect(tags).to all(be_frozen)
        expect(tags).not_to equal(mutable)
        expect(mutable).not_to be_frozen
        expect(mutable.first).not_to be_frozen
      end
    end

    describe "nested DTO items" do
      it "builds a frozen list of instances" do
        result = order.validate("tags" => ["a"], "items" => [{ "sku" => "AB", "qty" => 1 }, { "sku" => "C", "qty" => "2" }])
        expect(result.items.map(&:qty)).to eq([1, 2])
        expect(result.items).to be_frozen.and all(be_a(item))
      end

      it "reports item errors with the index in the path" do
        result = order.validate("tags" => ["a"], "items" => [{ "sku" => "ab", "qty" => 0 }, "x", { "sku" => "A", "qty" => 1 }])
        expect(error_list(result)).to eq([[[:items, 0, :sku], :string_pattern_mismatch], [[:items, 0, :qty], :greater_than], [[:items, 1], :model_type]])
      end

      it "passes instances of the item class as they are" do
        existing = item.validate!("sku" => "AB", "qty" => 1)
        expect(order.validate("tags" => ["a"], "items" => [existing]).items.first).to equal(existing)
      end

      it "makes a class recursive through a list of itself, with max_depth" do
        tree = dto("Tree", max_depth: 3) { Field(Integer); attr_reader :v; Field(List[Tree], default: []); attr_reader :children }
        expect(Adornment::Model::IR.recursive?(tree)).to be(true)
        deep = { "v" => 1, "children" => [{ "v" => 2, "children" => [{ "v" => 3, "children" => [{ "v" => 4, "children" => [{ "v" => 5 }] }] }] }] }
        expect(error_list(tree.validate(deep))).to eq([[[:children, 0, :children, 0, :children, 0, :children, 0], :depth_exceeded]])
        expect(tree.validate({ "v" => 1, "children" => [{ "v" => 2 }] }).children.first.children).to eq([])
      end
    end

    describe "defaults" do
      it "shares a literal list default, deep-frozen" do
        expect(order.validate("tags" => ["a"]).nums).to equal(order.validate("tags" => ["b"]).nums)
        expect(order.validate("tags" => ["a"]).nums).to eq([]).and be_frozen
      end

      it "checks a literal list default against the size and each item" do
        expect { dto { Field(List[String], max_items: 1, default: %w[a b]) } }.to raise_error(Adornment::Model::DefinitionError, /does not meet max_items: 1/)
        expect { dto { Field(List[String, max_length: 1], default: %w[abc]) } }.to raise_error(Adornment::Model::DefinitionError, /"abc" does not meet max_length: 1/)
        expect { dto { Field(List[Integer], default: [1, "2"]) } }.to raise_error(Adornment::Model::DefinitionError, /must be an integer/)
        expect { dto { Field(List[Integer], default: 1) } }.to raise_error(Adornment::Model::DefinitionError, /must be an Array/)
      end

      it "copies a factory's list, never freezing the factory's object" do
        shared = [String.new("a")]
        klass = dto { Field(List[String], default: -> { shared }); attr_reader :t }
        value = klass.validate({}).t
        expect(value).to eq(["a"]).and be_frozen
        expect(value.first).to be_frozen
        expect(shared).not_to be_frozen
        expect(shared.first).not_to be_frozen
      end
    end

    describe "constraints at each level" do
      it "constrains the list with Field's keywords and each item with List's" do
        klass = dto("Levels") { Field(List[Integer, gt: 0, le: 9], min_items: 1, max_items: 2); attr_reader :n }
        expect(klass.validate("n" => [1, 9]).n).to eq([1, 9])
        expect(error_list(klass.validate("n" => [0, 10]))).to eq([[[:n, 0], :greater_than], [[:n, 1], :less_than_equal]])
        expect(error_list(klass.validate("n" => [1, 2, 3]))).to eq([[[:n], :too_long]])
        expect(error_list(klass.validate("n" => []))).to eq([[[:n], :too_short]])
      end
    end

    describe "lists of lists" do
      let(:matrix) do
        dto("Matrix") { Field(List[List[Integer, gt: 0], max_items: 2], max_items: 3); attr_reader :rows }
      end

      it "validates every level into frozen lists, coercing items in lax mode" do
        result = matrix.validate("rows" => [[1, "2"], [3]])
        expect(result.rows).to eq([[1, 2], [3]]).and be_frozen
        expect(result.rows).to all(be_frozen)
        expect(result.to_h).to eq(rows: [[1, 2], [3]])
      end

      it "puts an item's error under every index: [field, row, column]" do
        result = matrix.validate("rows" => [[1, 0], [1, 2, 3], "x", [-1, -2]])
        expect(error_list(result)).to eq([[[:rows], :too_long]])
        result = matrix.validate("rows" => [[1, 0], [1, 2, 3], "x"])
        expect(error_list(result)).to eq([[[:rows, 0, 1], :greater_than], [[:rows, 1], :too_long], [[:rows, 2], :list_type]])
        expect(result.messages).to eq(["rows.0.1: Input should be greater than 0", "rows.1: List should have at most 2 items after validation", "rows.2: Input should be a valid list"])
      end

      it "reuses frozen inner lists that need no change, and copies the rest" do
        row = [1, 2].freeze
        rows = [row, [3]].freeze
        result = matrix.validate("rows" => rows)
        expect(result.rows.first).to equal(row)
        expect(result.rows).not_to equal(rows) # its second row was not frozen
        expect(matrix.validate("rows" => [row].freeze).rows).to eq([row])
      end

      it "holds lists of nested classes, dumped by their class" do
        grid = dto("Grid") { Field(List[List[Item]]); attr_reader :cells }
        result = grid.validate("cells" => [[{ "sku" => "A", "qty" => 1 }], []])
        expect(result.cells.first.first).to be_a(item)
        expect(result.to_h).to eq(cells: [[{ sku: "A", qty: 1 }], []])
        expect(error_list(grid.validate("cells" => [[{ "sku" => "a", "qty" => 1 }]]))).to eq([[[:cells, 0, 0, :sku], :string_pattern_mismatch]])
      end
    end

    describe "item validators" do
      let(:tagged) do
        dto("Tagged") do
          Field(List[String, min_length: 1, validate: :normalized], max_items: 4)
          attr_reader :tags

          def self.normalized(tag) = tag == "bad" ? Adornment::Model.error("is not allowed here", code: :banned) : (tag.match?(/[A-Z]/) ? tag.downcase : tag)
        end
      end

      it "passes an item through, or transforms it into a copy of the list" do
        same = %w[a b].map(&:freeze).freeze
        expect(tagged.validate("tags" => same).tags).to equal(same)
        result = tagged.validate("tags" => ["A", "b"])
        expect(result.tags).to eq(%w[a b]).and be_frozen
      end

      it "reports a validator's error at the item's index, and checks every item" do
        result = tagged.validate("tags" => ["bad", "ok", "bad"])
        expect(result.errors.map { |e| [e.path, e.code, e.message] }).to eq([[[:tags, 0], :banned, "is not allowed here"],
                                                                             [[:tags, 2], :banned, "is not allowed here"]])
      end

      it "skips an item that already failed its checks" do
        calls = []
        klass = dto("Counted") do
          Field(List[Integer, gt: 0, validate: :seen]); attr_reader :n
          define_singleton_method(:seen) { |n| calls << n; n }
        end
        expect(error_list(klass.validate("n" => [1, 0, 2]))).to eq([[[:n, 1], :greater_than]])
        expect(calls).to eq([1, 2])
      end

      it "runs on a nested class's item after the class validated it" do
        klass = dto("Shipping") do
          Field(List[Item, validate: :stocked]); attr_reader :items

          def self.stocked(item) = item.qty > 5 ? Adornment::Model.error("out of stock") : item
        end
        expect(klass.validate("items" => [{ "sku" => "A", "qty" => 1 }]).items.first.qty).to eq(1)
        expect(error_list(klass.validate("items" => [{ "sku" => "A", "qty" => 9 }, { "sku" => "a", "qty" => 9 }])))
          .to eq([[[:items, 0], :custom], [[:items, 1, :sku], :string_pattern_mismatch]])
      end

      it "keeps an item validator's result by reference when it is not a String, list or Hash" do
        box = Struct.new(:n)
        made = Hash.new { |objects, n| objects[n] = box.new(n) } # one object per value, however often it runs
        klass = dto("Boxed") do
          Field(List[Integer, validate: :box]); attr_reader :boxes

          define_singleton_method(:box) { |n| made[n] }
        end
        boxes = klass.validate("boxes" => [1, 2]).boxes
        expect(boxes.map(&:n)).to eq([1, 2])
        expect(boxes.map(&:frozen?)).to eq([false, false]) # the Frozen rule: other objects are not copied
        expect(boxes).to be_frozen
      end

      it "runs at its own level of a list of lists" do
        klass = dto("Rows") do
          Field(List[List[Integer, validate: :even], validate: :pair]); attr_reader :rows

          def self.even(n) = n.even? ? n : Adornment::Model.error("must be even")
          def self.pair(row) = row.size == 2 ? row : Adornment::Model.error("must hold two numbers")
        end
        expect(klass.validate("rows" => [[2, 4]]).rows).to eq([[2, 4]])
        expect(error_list(klass.validate("rows" => [[2, 3], [2]]))).to eq([[[:rows, 0, 1], :custom], [[:rows, 1], :custom]])
      end

      it "leaves the field's own validators for a list whose items are all clean" do
        calls = []
        klass = dto("Whole") do
          Field(List[Integer, gt: 0, validate: :item_ok]); attr_reader :n

          def self.item_ok(n) = n
          define_singleton_method(:whole) { |list| calls << list; list }
          Validates(:n)
          def self.checked(list) = whole(list)
        end
        klass.validate("n" => [1, 0])
        expect(calls).to be_empty
        klass.validate("n" => [1, 2])
        expect(calls).to eq([[1, 2]])
      end
    end

    describe "declaration errors" do
      def declared(&) = expect { dto("Declared", &) }

      it "rejects a list without one item type, the [T] form, and keywords List does not take" do
        declared { Field(List[]) }.to raise_error(DefinitionError, /List needs one item type: List\[String\]/)
        declared { Field(List[String, Integer]) }.to raise_error(DefinitionError, /List takes one item type, got String, Integer/)
        declared { Field([String]) }.to raise_error(DefinitionError, /\[String\] is not a type: write a list as List\[String\]/)
        declared { Field(List[String, default: "a"]) }.to raise_error(DefinitionError, /default: belongs to Field/)
        declared { Field(List[String, optional: true]) }.to raise_error(DefinitionError, /optional: is gone: write List\[Optional\[T\]\]/)
        declared { Field(List[String, validate: "x"]) }.to raise_error(DefinitionError, /validate: takes a method name or a list of them/)
        declared { Field(String, validate: :x) }.to raise_error(DefinitionError, /validate: goes only inside List\[\.\.\.\].*Validates\(:name\)/)
      end

      it "names the level a misplaced constraint belongs to, at the Field line" do
        line = __LINE__ + 1
        declared { Field(List[String], min_length: 1) }
          .to raise_error(DefinitionError, /:#{line}: min_length: applies to the items, not the list; did you mean List\[String, min_length: 1\]\?/)
        declared { Field(List[String, max_items: 3]) }.to raise_error(DefinitionError, /max_items: applies to List, not String/)
        declared { Field(String, min_items: 1) }.to raise_error(DefinitionError, /min_items: applies to List, not String/)
        declared { Field(List[String, gt: 1]) }.to raise_error(DefinitionError, /gt: is not a constraint of String fields/)
        declared { Field(List[Item], max_length: 1) }.to raise_error(DefinitionError, /max_length: is not a constraint of List fields \(allowed: min_items:, max_items:\)/)
        declared { Field(List[String, min_lenght: 1]) }.to raise_error(DefinitionError, /unknown keyword min_lenght:; did you mean min_length:\?/)
      end

      it "checks sizes and literal defaults at every level" do
        declared { Field(List[String], min_items: 3, max_items: 1) }.to raise_error(DefinitionError, /greater than max_items/)
        declared { Field(List[String], max_items: -1) }.to raise_error(DefinitionError, /non-negative Integer/)
        declared { Field(List[List[Integer, gt: 0], max_items: 1], default: [[1], [2, 3]]) }
          .to raise_error(DefinitionError, /default: \[2, 3\] does not meet max_items: 1/)
        declared { Field(List[List[Integer, gt: 0]], default: [[1, 0]]) }.to raise_error(DefinitionError, /default: 0 does not meet gt: 0/)
        declared { Field(List[String, in: %w[a a]]) }.to raise_error(DefinitionError, /in: lists "a" more than once/)
      end

      it "requires each item validator to be a singleton method taking the item" do
        missing = dto("Missing") { Field(List[String, validate: :nope]); attr_reader :t }
        expect { missing.validate({}) }.to raise_error(DefinitionError, /item validator nope of t \(validate: :nope\) is not defined/)
        two = dto("Two") { Field(List[String, validate: :two]); attr_reader :t; def self.two(_a, _b) = nil }
        expect { two.validate({}) }.to raise_error(DefinitionError, /takes the value as its one argument/)
      end
    end

    it "describes every level in the IR" do
      field = order.schema[:fields].first
      expect(field[:type]).to eq(kind: :list, nullable: false, constraints: { min_items: 1, max_items: 3 }, shown: { min_items: "1", max_items: "3" },
                                 validators: [], item: { kind: :string, nullable: false, constraints: { max_length: 3 }, shown: { max_length: "3" }, validators: [] })
      expect(order.schema[:fields][2][:type]).to include(nullable: true)
      expect(order.schema[:fields][2][:type][:item]).to eq(kind: :dto, nullable: false, class: item, constraints: {}, shown: {}, validators: [])
    end
  end
end

# frozen_string_literal: true

# Types are tested with Module#=== (`Integer === v`), never with a method of the value: an object
# can override `is_a?`, `instance_of?`, `kind_of?` or `class`, not `Module#===`.
# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: type checks" do
    # Claims to be every type it is asked about.
    def impostor
      Object.new.tap do |o|
        def o.is_a?(_) = true
        def o.kind_of?(_) = true
        def o.instance_of?(_) = true
        def o.class = String
        def o.>(_) = true
        def o.length = 3
      end
    end

    let!(:item) { dto("Item") { Field(Integer); attr_reader :n } }
    let(:klass) do
      dto("Checked", mode: :strict) do
        Field(Optional[Integer], gt: 0, default: nil)
        attr_reader :i

        Field(Optional[String], max_length: 5, default: nil)
        attr_reader :s

        Field(Optional[Symbol], default: nil)
        attr_reader :y

        Field(Optional[Item], default: nil)
        attr_reader :item

        Field(Optional[List[Integer]], default: nil)
        attr_reader :list
      end
    end

    it "rejects objects that only claim to be the declared type" do
      fake = impostor
      expect(error_list(klass.validate("i" => fake, "s" => fake, "y" => fake, "item" => fake, "list" => fake)))
        .to eq([[[:i], :int_type], [[:s], :string_type], [[:y], :symbol_type], [[:item], :model_type], [[:list], :list_type]])
    end

    it "does the same in lax mode, where coercers test types too" do
      lax = dto("LaxChecked") { Field(Integer); attr_reader :i; Field(Adornment::Model::Boolean); attr_reader :b; Field(String); attr_reader :s }
      fake = impostor
      expect(error_list(lax.validate("i" => fake, "b" => fake, "s" => fake))).to eq([[[:i], :int_type], [[:b], :bool_type], [[:s], :string_type]])
    end

    it "reads an Array subclass through a plain copy, never through its own methods" do
      lying = Class.new(Array) do
        def [](_) = "lie"
        def size = 0
        def each(*) = nil
      end
      result = klass.validate("list" => lying.new([1, 2]))
      expect(result.list).to eq([1, 2]).and be_frozen
      expect(result.list).to be_instance_of(Array)
    end

    it "copies a String subclass in lax mode and rejects it in strict mode" do
      sub = Class.new(String) { def length = 0 }
      lax = dto("LaxString") { Field(String, min_length: 2); attr_reader :s }
      expect(lax.validate("s" => sub.new("abc")).s).to be_instance_of(String).and eq("abc")
      expect(error_list(klass.validate("s" => sub.new("abc")))).to eq([[[:s], :string_type]])
    end

    # The time to read a number grows faster than its digits.
    it "reads no Integer text of more than 10 000 characters, as a value and as a map's key" do
      lax = dto("LaxDigits") { Field(Integer); attr_reader :i; Field(Map[Integer, Integer], default: {}); attr_reader :m }
      longest = "7" * 10_000
      expect(lax.validate("i" => longest, "m" => { longest => longest }).to_h).to eq(i: longest.to_i, m: { longest.to_i => longest.to_i })
      over = "7" * 10_001
      expect(error_list(lax.validate("i" => over, "m" => { over => 1 }))).to eq([[[:i], :int_parsing], [[:m, over, :"[key]"], :int_parsing]])
      expect(lax.validate("i" => over.to_i).i).to eq(over.to_i)
    end
  end
end

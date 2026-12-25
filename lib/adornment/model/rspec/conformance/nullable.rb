# frozen_string_literal: true

require "json"

# In Adornment::Model lexically, so class bodies written as blocks resolve List and Optional.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: nullable types (Optional)" do
    # Nullability is the type's (`Optional[T]`), omittability the field's (`default:`).
    #
    # | declaration                     | key missing | nil given |
    # |---------------------------------|-------------|-----------|
    # | Field T                         | :missing    | type error|
    # | Field Optional[T]               | :missing    | nil       |
    # | Field Optional[T], default: nil | nil         | nil       |
    # | Field T, default: x             | x           | type error|
    # | Field Optional[T], default: x   | x           | nil       |
    let!(:inner) { dto("NInner") { Field(Integer); attr_reader :n } }

    # One class per row, for a type and a valid literal default of it.
    def rows(type, default)
      {
        plain: dto("NPlain") { Field(type); attr_reader :v },
        nullable: dto("NNullable") { Field(Optional[type]); attr_reader :v },
        nullable_nil_default: dto("NNilDefault") { Field(Optional[type], default: nil); attr_reader :v },
        default: dto("NDefault") { Field(type, default: default); attr_reader :v },
        nullable_default: dto("NBoth") { Field(Optional[type], default: default); attr_reader :v }
      }
    end

    def outcome(result) = result.failure? ? error_list(result).first.last : [:value, result.v]

    # Row => [what a missing key gives, what a given nil gives] (a method: a constant here would
    # land in Adornment::Model). `type` is the type's own error for nil.
    def table(type) = {
      plain: [:missing, type],
      nullable: [:missing, [:value, nil]],
      nullable_nil_default: [[:value, nil], [:value, nil]],
      default: [:default, type],
      nullable_default: [:default, [:value, nil]]
    }.freeze

    { "a scalar" => [String, "x", :string_type], "a list" => [List[Integer], [1].freeze, :list_type] }.each do |what, (type, default, code)|
      it "follows the table for #{what}" do
        rows(type, default).each do |row, klass|
          missing, given_nil = table(code).fetch(row)
          missing = [:value, default] if missing == :default
          expect([row, outcome(klass.validate({}))]).to eq([row, missing])
          expect([row, outcome(klass.validate("v" => nil))]).to eq([row, given_nil])
        end
      end
    end

    it "follows the table for a nested class" do
      default = inner.validate!("n" => 1)
      rows(NInner, default).each do |row, klass|
        missing, given_nil = table(:model_type).fetch(row)
        missing = [:value, default] if missing == :default
        expect([row, outcome(klass.validate({}))]).to eq([row, missing])
        expect([row, outcome(klass.validate("v" => nil))]).to eq([row, given_nil])
      end
    end

    it "applies the constraints only to values that are not nil" do
      klass = dto("NConstrained") { Field(Optional[String], min_length: 2); attr_reader :s }
      expect(klass.validate("s" => nil).s).to be_nil
      expect(error_list(klass.validate("s" => "a"))).to eq([[[:s], :string_too_short]])
    end

    it "never coerces to nil in lax mode, and reads JSON null as nil" do
      klass = dto("NLax") { Field(Optional[Integer]); attr_reader :i; Field(Optional[String]); attr_reader :s }
      expect(error_list(klass.validate("i" => "", "s" => nil))).to eq([[[:i], :int_parsing]])
      expect(klass.validate("i" => nil, "s" => "").s).to eq("")
      expect(klass.validate_json('{"i": null, "s": null}').to_h).to eq(i: nil, s: nil)
    end

    it "counts a given nil as a present key under extra: :forbid" do
      klass = dto("NForbid", extra: :forbid) { Field(Optional[Integer]); attr_reader :i; Field(Optional[Integer], default: nil); attr_reader :j }
      expect(klass.validate("i" => nil).to_h).to eq(i: nil, j: nil)
      expect(error_list(klass.validate("i" => nil, "x" => nil))).to eq([[["x"], :extra_forbidden]])
    end

    it "gives the field's validators a given nil, never a default, and item validators no nil at all" do
      calls = []
      klass = dto("NValidated") do
        Field(Optional[Integer], default: 7); attr_reader :n
        Field(List[Optional[Integer], validate: :item], default: []); attr_reader :items
        Validates(:n)
        define_singleton_method(:field) { |value| (calls << [:field, value]) && value }
        define_singleton_method(:item) { |value| (calls << [:item, value]) && value }
      end
      expect(klass.validate({}).n).to eq(7)
      expect(calls).to eq([])
      klass.validate("n" => nil, "items" => [1, nil, 2])
      expect(calls).to eq([[:field, nil], [:item, 1], [:item, 2]])
    end

    it "passes nil items of a nullable item type, skipping their constraints, and keeps a frozen list" do
      klass = dto("NItems") { Field(List[Optional[String], min_length: 1]); attr_reader :tags }
      frozen = ["a", nil].map { |t| t&.freeze }.freeze
      expect(klass.validate("tags" => frozen).tags).to equal(frozen)
      expect(error_list(klass.validate("tags" => [nil, "", nil]))).to eq([[[:tags, 1], :string_too_short]])
      strict = dto("NStrictItems") { Field(List[String]); attr_reader :tags }
      expect(error_list(strict.validate("tags" => ["a", nil]))).to eq([[[:tags, 1], :string_type]])
      nested = dto("NNestedItems") { Field(List[Optional[NInner]]); attr_reader :items }
      expect(nested.validate("items" => [nil, { "n" => 1 }]).to_h).to eq(items: [nil, { n: 1 }])
    end

    it "takes the nested example: an omittable, nullable list of nullable strings" do
      klass = dto("NExample") { Field(Optional[List[Optional[String], min_length: 1]], max_items: 10, default: nil); attr_reader :tags }
      expect(klass.validate({}).tags).to be_nil
      expect(klass.validate("tags" => nil).tags).to be_nil
      expect(klass.validate("tags" => ["a", nil]).tags).to eq(["a", nil])
      expect(error_list(klass.validate("tags" => [""] * 11))).to eq([[[:tags], :too_long]])
      expect(error_list(klass.validate("tags" => ["", nil]))).to eq([[[:tags, 0], :string_too_short]])
      expect(klass.validate("tags" => nil).to_h).to eq(tags: nil)
    end

    describe "declaration errors" do
      def declared(&) = expect { dto("NDeclared", &) }
      # The message, after the location of the Field line (in this file).
      def at_field(text) = /nullable\.rb:\d+: #{Regexp.escape(text)}/

      it "rejects Optional without one type, with keywords, or twice" do
        declared { Field(Optional[]) }.to raise_error(DefinitionError, at_field("Optional needs one type: Optional[String]"))
        declared { Field(Optional[String, Integer]) }.to raise_error(DefinitionError, at_field("Optional takes one type, got String, Integer"))
        declared { Field(Optional[String, min_length: 1]) }.to raise_error(
          DefinitionError, at_field("Optional[String, min_length: 1]: Optional takes no keywords; they belong to the enclosing " \
                                    "position (Field Optional[String], min_length: 1 or List[Optional[String], min_length: 1])")
        )
        declared { Field(Optional[Optional[String]]) }.to raise_error(DefinitionError, at_field("Optional[Optional[String]]: Optional[Optional[...]] is redundant"))
      end

      it "rejects nil where the type does not allow it, at the Field line" do
        line = __LINE__ + 1
        declared { Field(String, default: nil) }.to raise_error(DefinitionError, /:#{line}: default: nil requires Optional\[\.\.\.\]/)
        declared { Field(List[String], default: ["a", nil]) }.to raise_error(DefinitionError, at_field("default: nil requires Optional[...]"))
        expect(dto("NNilItems") { Field(List[Optional[String]], default: ["a", nil]); attr_reader :t }.validate({}).t).to eq(["a", nil])
        declared { Field(Optional[String], in: ["a", nil]) }.to raise_error(DefinitionError, at_field("in: members must be String values, got nil"))
      end

      it "names the removed optional:" do
        declared { Field(String, optional: true) }.to raise_error(DefinitionError, at_field("optional: is gone: use Optional[T] (and default: nil to make it omittable)"))
      end
    end

    it "describes nullability on the type nodes" do
      klass = dto("NIR") { Field(Optional[List[Optional[String]]], default: nil); attr_reader :t }
      type = klass.schema[:fields].first[:type]
      expect([type[:nullable], type[:item][:nullable]]).to eq([true, true])
      expect(klass.schema[:fields].first).to include(required: false, default: nil)
      expect(klass.schema[:features]).to include(:nullable, :nullable_items).and(satisfy { |f| !f.include?(:defaults) })
    end

    it "reads nil items wherever they are: first, last, alone, and beside items that are converted or refused" do
      numbers = dto("NNumbers") { Field(List[Optional[Integer], gt: 0], min_items: 1, max_items: 4); attr_reader :v }
      texts = dto("NTexts") { Field(List[Optional[String]]); attr_reader :v }
      { [nil] => [nil], [nil, nil] => [nil, nil], [nil, 1, nil] => [nil, 1, nil], [nil, "2", nil, 3] => [nil, 2, nil, 3] }.each do |given, kept|
        expect(numbers.validate("v" => given).v).to eq(kept).and be_frozen
      end
      expect(error_list(numbers.validate("v" => [nil, 0, nil, "x"]))).to eq([[[:v, 1], :greater_than], [[:v, 3], :int_parsing]])
      expect(error_list(numbers.validate("v" => []))).to eq([[[:v], :too_short]])
      expect(error_list(numbers.validate("v" => [nil] * 5))).to eq([[[:v], :too_long]])
      given = [+"a", nil, +"b", nil]
      stored = texts.validate("v" => given).v
      expect(stored).to eq(["a", nil, "b", nil]).and be_frozen.and all(be_frozen)
      expect(given).to satisfy { |list| !list.frozen? && !list.first.frozen? }
      expect(error_list(texts.validate("v" => [nil, "\xFF", nil]))).to eq([[[:v, 1], :string_unicode]])
    end
  end
end

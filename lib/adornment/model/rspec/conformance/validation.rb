# frozen_string_literal: true

# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: validation (flat scalars)" do
    let(:user) do
      dto("User", mode: :lax, extra: :forbid) do
        Field(Integer, gt: 0)
        attr_reader :id

        Field(String, min_length: 1, max_length: 5)
        attr_reader :name

        Field(String, in: %w[admin user])
        attr_reader :role

        Field(Float, ge: 0, le: 1)
        attr_reader :score

        Field(Adornment::Model::Boolean)
        attr_reader :active

        Field(Symbol, in: %i[a b])
        attr_reader :tier
      end
    end
    let(:valid) { { "id" => 7, "name" => "Ada", "role" => "user", "score" => 0.5, "active" => true, "tier" => :a } }

    it "returns a frozen instance with readers" do
      result = user.validate(valid)
      expect(result).to be_a(user).and be_frozen
      expect([result.id, result.name, result.role, result.score, result.active, result.tier]).to eq([7, "Ada", "user", 0.5, true, :a])
      expect(result.failure?).to be(false)
      expect(result.to_h).to eq(id: 7, name: "Ada", role: "user", score: 0.5, active: true, tier: :a)
    end

    it "collects every issue by path, one per field (the first failing check)" do
      result = user.validate("id" => 0, "name" => "toolong", "role" => "root", "score" => 2.0, "active" => 3,
                             "tier" => :c, "zz" => 1)
      expect(result).to be_a(Adornment::Model::Failure).and be_frozen
      expect(result.failure?).to be(true)
      expect(codes(result)).to eq([:id] => :greater_than, [:name] => :string_too_long, [:role] => :literal_error, [:score] => :less_than_equal,
                                  [:active] => :bool_parsing, [:tier] => :literal_error, ["zz"] => :extra_forbidden)
      expect(result.to_h.fetch([:id]).message).to eq("Input should be greater than 0")
      expect(result.messages).to include("score: Input should be less than or equal to 1", "zz: Extra inputs are not permitted")
    end

    it "reports a symbol key under string keys as an extra key; to_h keeps the field's own error" do
      expect(codes(user.validate(valid.merge(id: 1)))).to eq([:id] => :extra_forbidden)
      both = user.validate(valid.merge("id" => 0, id: 1))
      expect(error_list(both)).to eq([[[:id], :greater_than], [[:id], :extra_forbidden]])
      expect(codes(both)).to eq([:id] => :greater_than)
    end

    describe "the error list" do
      it "lists errors in input order: fields as declared, then undeclared keys" do
        result = user.validate("zz" => 1, "tier" => :c, "id" => 0)
        expect(error_list(result)).to eq([[[:id], :greater_than], [[:name], :missing], [[:role], :missing], [[:score], :missing],
                                          [[:active], :missing], [[:tier], :literal_error], [["zz"], :extra_forbidden]])
        expect(result.errors).to be_frozen.and all(be_frozen)
        expect(result.errors.first.to_h).to eq(type: :greater_than, loc: [:id], msg: "Input should be greater than 0", input: 0, ctx: { gt: 0 })
        expect(result.errors.first.to_h.keys).to eq(%i[type loc msg input ctx])
        expect(result.errors[1].to_h.keys).to eq(%i[type loc msg input])
        expect(result.errors.first.to_s).to eq("id: Input should be greater than 0")
      end

      it "precompiles the errors: two failures share them, and each reads its own input" do
        a = user.validate("id" => 0)
        b = user.validate("id" => -1)
        expect(a.nodes.first).to equal(b.nodes.first)
        expect(a.errors.first).to eq(b.errors.first)
        expect([a.errors.first.input, b.errors.first.input]).to eq([0, -1])
      end
    end

    it "reports missing keys" do
      expect(codes(user.validate({}))).to eq(%i[id name role score active tier].to_h { |f| [[f], :missing] })
    end

    it "skips the undeclared-key scan when the input has only declared keys" do
      user.__model_compile!
      expect(Adornment::Model::Extra).not_to receive(:forbid)
      user.validate(valid)
    end

    it "rejects a non-Hash input: one Failure per input, its errors shared" do
      expect(codes(user.validate([1]))).to eq([] => :model_type)
      expect(user.validate(nil).nodes).to equal(user.validate(5).nodes)
      expect(user.validate([1]).errors.map(&:to_h))
        .to eq([{ type: :model_type, loc: [], msg: "Input should be a valid dictionary", input: [1], ctx: { class_name: user.name } }])
    end

    it "coerces text in lax mode" do
      result = user.validate(valid.merge("id" => "+12", "score" => "1", "active" => "Yes", "tier" => "b", "name" => :Bob))
      expect(result.to_h).to include(id: 12, score: 1.0, active: true, tier: :b, name: "Bob")
      expect(user.validate(valid.merge("id" => 3.0)).id).to eq(3)
      expect(codes(user.validate(valid.merge("id" => 3.5, "score" => "1e400", "active" => "maybe"))))
        .to eq([:id] => :int_from_float, [:score] => :finite_number, [:active] => :bool_parsing)
      expect(codes(user.validate(valid.merge("score" => Float::NAN)))).to eq([:score] => :finite_number)
    end

    it "coerces Boolean in lax mode: 1 and 0, and boolean text in any case" do
      flag = dto("Flag") { Field(Boolean); attr_reader :b }
      { 1 => true, 0 => false, "true" => true, "FALSE" => false, "1" => true, "0" => false, "Yes" => true, "no" => false,
        "On" => true, "OFF" => false, "t" => true, "F" => false, "y" => true, "N" => false }.each do |given, value|
        expect([given, flag.validate("b" => given).b]).to eq([given, value])
      end
      [2, -1, 10**30, "maybe", "", " true", "tru", "yes!"].each do |given|
        expect([given, error_list(flag.validate("b" => given))]).to eq([given, [[[:b], :bool_parsing]]])
      end
      [1.0, 0.0, nil, [], :true].each do |given|
        expect([given, error_list(flag.validate("b" => given))]).to eq([given, [[[:b], :bool_type]]])
      end
      strict = dto("StrictFlag", mode: :strict) { Field(Boolean); attr_reader :b }
      [1, 0, "true", "y"].each { |given| expect([given, error_list(strict.validate("b" => given))]).to eq([given, [[[:b], :bool_type]]]) }
      expect(flag.validate_json('{"b":1}').b).to be(true)
      expect(error_list(strict.validate_json('{"b":1}'))).to eq([[[:b], :bool_type]])
    end

    it "accepts only exact types in strict mode" do
      strict = dto("Strict", mode: :strict) do
        Field(Integer)
        attr_reader :i

        Field(Float)
        attr_reader :f

        Field(String)
        attr_reader :s
      end
      expect(strict.validate("i" => 1, "f" => 1.5, "s" => "x").to_h).to eq(i: 1, f: 1.5, s: "x")
      expect(codes(strict.validate("i" => "1", "f" => 1, "s" => :x))).to eq([:i] => :int_type, [:f] => :float_type, [:s] => :string_type)
      expect(codes(strict.validate("i" => 1.0, "f" => Float::INFINITY, "s" => Class.new(String).new("x"))))
        .to eq([:i] => :int_type, [:f] => :finite_number, [:s] => :string_type)
    end

    it "ignores undeclared keys by default" do
      klass = dto { Field(Integer); attr_reader :a }
      expect(klass.validate("a" => 1, "b" => 2).to_h).to eq(a: 1)
      expect(klass.model_config).to eq(Adornment::Model::Config.new(mode: :lax, extra: :ignore, keys: :string, max_depth: 64, pattern_timeout: nil, engine: nil, frozen: true))
    end

    it "reads symbol keys with keys: :symbol" do
      klass = dto(keys: :symbol, extra: :forbid) { Field(Integer); attr_reader :a }
      expect(klass.validate(a: 1).a).to eq(1)
      expect(codes(klass.validate("a" => 1))).to eq([:a] => :missing, ["a"] => :extra_forbidden)
    end

    it "builds from keywords with new, whatever keys: says" do
      expect(user.new(**valid.transform_keys(&:to_sym)).id).to eq(7)
      expect { user.new(id: 1) }.to raise_error(Adornment::Model::ValidationError, /User is invalid: name: Field required/) do |e|
        expect(e.dto).to eq(user)
        expect(e.errors.map(&:path)).to include([:name])
      end
    end

    it "raises from validate!" do
      expect(user.validate!(valid).id).to eq(7)
      expect { user.validate!(valid.merge("id" => -1)) }.to raise_error(Adornment::Model::ValidationError, /id: Input should be greater than 0/)
    end

    describe "immutability" do
      it "keeps frozen strings and copies mutable ones, never freezing the caller's objects" do
        frozen = "Ada"
        mutable = +"Bob"
        kept = user.validate(valid.merge("name" => frozen))
        copied = user.validate(valid.merge("name" => mutable))
        expect(kept.name).to equal(frozen)
        expect(copied.name).to eq("Bob").and be_frozen
        expect(copied.name).not_to equal(mutable)
        expect(mutable).not_to be_frozen
      end

      it "has no writers and rejects a second initialization" do
        result = user.validate(valid)
        expect(result).not_to respond_to(:id=)
        expect { result.__model_init(1, 2, 3, 4, 5, 6) }.to raise_error(FrozenError)
      end

      it "gives every instance the same ivar order" do
        a = user.validate(valid)
        b = user.validate(valid.to_a.reverse.to_h)
        expect(b.instance_variables).to eq(a.instance_variables)
        expect(a.instance_variables).to eq(%i[@id @name @role @score @active @tier])
      end
    end

    describe "compilation" do
      it "compiles on first use and replaces the stubs" do
        expect(user.model_compiled?).to be(false)
        user.validate(valid)
        expect(user.model_compiled?).to be(true)
        expect(user.method(:validate).owner).to eq(user.singleton_class)
        expect(user.method(:validate!).owner).to eq(user.singleton_class)
      end

      it "compiles every class with compile_all!, and raises for one that cannot compile" do
        klass = user
        allow(Adornment::Model).to receive(:classes).and_return([klass])
        expect(Adornment::Model.compile_all!).to eq([klass])
        expect(klass.model_compiled?).to be(true)

        broken = dto("Broken") { Field(Integer) }
        allow(Adornment::Model).to receive(:classes).and_return([broken])
        expect { Adornment::Model.compile_all! }.to raise_error(Adornment::Model::DefinitionError, /Broken: a declaration has no method after it/)
      end

      it "compiles once under concurrent first calls" do
        klass = user
        results = 8.times.map { Thread.new { klass.validate(valid) } }.map(&:value)
        expect(results).to all(be_a(klass))
      end

      it "exposes a frozen schema" do
        expect(user.schema).to be_frozen
        expect(user.schema[:config]).to eq(mode: :lax, extra: :forbid, keys: :string, max_depth: 64, pattern_timeout: nil, frozen: true)
        expect(user.schema[:fields].first).to match(name: :id, type: { kind: :integer, nullable: false, constraints: { gt: 0 }, shown: { gt: "0" }, validators: [] },
                                                    required: true,
                                                    location: a_string_matching(%r{/rspec/conformance/validation\.rb:\d+\z}))
        expect(user.schema[:recursive]).to be(false)
        expect(user.schema[:fields]).to all(be_frozen)
      end
    end

    describe "boolean text" do
      let(:flag) { dto("FlagText") { Field(Boolean); attr_reader :b } }
      let(:words) { { true => %w[true 1 on yes t y], false => %w[false 0 off no f n] } }

      def spellings(word)
        first, *rest = word.chars.map { |char| [char, char.upcase].uniq }
        first.product(*rest).map(&:join)
      end

      it "is one of twelve words, in ASCII letters of either case, in any ASCII-compatible encoding" do
        words.each do |value, texts|
          texts.flat_map { |word| spellings(word) }.each do |text|
            expect([text, flag.validate("b" => text).b]).to eq([text, value])
            expect([text, flag.validate("b" => text.b).b]).to eq([text, value])
            expect([text, flag.validate("b" => text.dup.force_encoding(Encoding::ISO_8859_1)).b]).to eq([text, value])
          end
        end
        expect(words.values.flatten.sum { |word| spellings(word).size }).to eq(82)
      end

      it "is read from a String subclass as a plain copy: none of its own methods run" do
        liar = Class.new(String) do
          %i[hash eql? == casecmp casecmp? downcase bytesize length size ascii_only? valid_encoding? encoding to_s to_str].each do |name|
            define_method(name) { |*| raise "called #{name}" }
          end
        end
        expect(flag.validate("b" => liar.new("Yes")).b).to be(true)
        expect(flag.validate("b" => liar.new("OFF")).b).to be(false)
        expect(error_list(flag.validate("b" => liar.new("maybe")))).to eq([[[:b], :bool_parsing]])
      end

      it "is nothing else: no other letters, no other encoding, no broken byte, nothing after the word" do
        refused = words.values.flatten.flat_map do |word|
          [
            "#{word}\n", " #{word}", "#{word} ", "#{word}\0", word * 2, "#{word}\xFF", "\xFF#{word}",
            word.encode(Encoding::UTF_16LE), word.encode(Encoding::UTF_16BE), word.encode(Encoding::UTF_32LE), word.dup.force_encoding(Encoding::UTF_7),
            word.tr("a-z0-9", "\uFF41-\uFF5A\uFF10-\uFF19")
          ]
        end
        # Letters that fold to ASCII ones: the long s (to "s"), the Kelvin sign (to "k"), a dotted capital I.
        refused += ["ye\u017F", "fal\u017Fe", "FAL\u017FE", "o\uFB00", "\u212A", "", "tru", "truee", "yes!", "x" * 100_000]
        refused.each { |text| expect([text, error_list(flag.validate("b" => text))]).to eq([text, [[[:b], :bool_parsing]]]) }
      end
    end
  end
end

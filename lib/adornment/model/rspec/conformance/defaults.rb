# frozen_string_literal: true

# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: optional fields and defaults" do
    let(:klass) do
      dto("Settings", extra: :forbid) do
        Field(String, default: "user", in: %w[user admin])
        attr_reader :role

        Field(Optional[String], default: nil)
        attr_reader :nick

        Field(Optional[Integer], default: 10, le: 100)
        attr_reader :limit

        Field(Symbol, default: -> { :fresh })
        attr_reader :tag

        Field(String, default: -> { String.new("built") })
        attr_reader :note
      end
    end

    it "fills missing keys: the default, the factory's result, or nil" do
      result = klass.validate({})
      expect(result.to_h).to eq(role: "user", nick: nil, limit: 10, tag: :fresh, note: "built")
      expect(result.note).to be_frozen
      expect(result.role).to equal(klass.validate({}).role) # literal defaults are shared
    end

    it "keeps an explicit nil for optional fields, even with a default" do
      expect(klass.validate("nick" => nil, "limit" => nil).to_h).to include(nick: nil, limit: nil)
    end

    it "rejects an explicit nil for fields that are not optional, even with a default" do
      expect(codes(klass.validate("role" => nil, "tag" => nil))).to eq([:role] => :string_type, [:tag] => :symbol_type)
    end

    it "validates given values as usual" do
      expect(codes(klass.validate("role" => "root", "limit" => 101))).to eq([:role] => :literal_error, [:limit] => :less_than_equal)
      expect(klass.validate("limit" => "7", "nick" => "n").to_h).to include(limit: 7, nick: "n")
    end

    it "counts present nil keys under extra: :forbid" do
      expect(klass.validate("nick" => nil, "limit" => nil, "role" => "admin")).to be_a(klass)
      expect(codes(klass.validate("nick" => nil, "zz" => nil))).to eq(["zz"] => :extra_forbidden)
    end

    it "counts present nils without the undeclared-key scan" do
      klass.__model_compile!
      expect(Adornment::Model::Extra).not_to receive(:forbid)
      klass.validate("nick" => nil, "limit" => nil, "role" => "admin", "tag" => :a, "note" => "n")
    end

    it "calls a factory once per missing key, and never when the key is given" do
      calls = 0
      counted = dto { Field(Integer, default: -> { calls += 1 }); attr_reader :n }
      counted.validate({})
      counted.validate("n" => 5)
      expect(calls).to eq(1)
    end

    it "deep-freezes literal defaults once, without freezing the declared object" do
      declared = String.new("x")
      frozen = dto { Field(String, default: declared); attr_reader :s }
      expect(frozen.validate({}).s).to eq("x").and be_frozen
      expect(declared).not_to be_frozen
    end

    describe "factory results" do
      it "never mutates a shared object a factory returns: the DTO gets a frozen copy" do
        shared = String.new("shared")
        klass = dto { Field(String, default: -> { shared }); attr_reader :s }
        value = klass.validate({}).s
        expect(value).to eq("shared").and be_frozen
        expect(value).not_to equal(shared)
        expect(shared).not_to be_frozen
      end

      it "keeps a deeply frozen result as it is, without copying" do
        frozen = "constant"
        klass = dto { Field(String, default: -> { frozen }); attr_reader :s }
        expect(klass.validate({}).s).to equal(frozen)
      end
    end

    it "describes optional and defaulted fields in the schema" do
      fields = klass.schema[:fields].to_h { |f| [f[:name], f.slice(:required, :default, :default_factory).merge(nullable: f[:type][:nullable])] }
      expect(fields[:role]).to eq(required: false, nullable: false, default: "user")
      expect(fields[:nick]).to eq(required: false, nullable: true, default: nil)
      expect(fields[:tag][:default_factory]).to be_a(Proc)
    end

    describe "declaration errors" do
      it "rejects a default of the wrong type, nil on a type that is not Optional, and lax-coercible text" do
        expect { dto { Field(Integer, default: "5") } }.to raise_error(Adornment::Model::DefinitionError, /default: must be an integer \(Integer\), got "5"/)
        expect { dto { Field(Integer, default: nil) } }.to raise_error(Adornment::Model::DefinitionError, /default: nil requires Optional\[\.\.\.\]: Integer is not nullable/)
        expect { dto { Field(Float, default: Float::NAN) } }.to raise_error(Adornment::Model::DefinitionError, /default: must be finite, got NaN/)
        expect { dto { Field(Adornment::Model::Boolean, default: "true") } }.to raise_error(Adornment::Model::DefinitionError, /true or false/)
      end

      it "rejects a literal default that breaks the field's constraints" do
        expect { dto { Field(Integer, gt: 0, default: 0) } }.to raise_error(Adornment::Model::DefinitionError, /default: 0 does not meet gt: 0/)
        expect { dto { Field(String, pattern: /\A\d+\z/, default: "x") } }.to raise_error(Adornment::Model::DefinitionError, /does not meet pattern:/)
        expect { dto { Field(String, in: %w[a], default: "b") } }.to raise_error(Adornment::Model::DefinitionError, /does not meet in:/)
      end

      it "rejects factories with parameters, and the removed optional:" do
        expect { dto { Field(Integer, default: ->(x) { x }) } }.to raise_error(Adornment::Model::DefinitionError, /takes no arguments, this one takes 1/)
        expect { dto { Field(Integer, optional: true) } }.to raise_error(Adornment::Model::DefinitionError, /optional: is gone: use Optional\[T\] \(and default: nil to make it omittable\)/)
      end

      it "accepts Boolean literal defaults, and nil for an Optional type" do
        expect(dto { Field(Adornment::Model::Boolean, default: false); attr_reader :b }.validate({}).b).to be(false)
        expect(dto { Field(Optional[Integer], default: nil); attr_reader :i }.validate({}).i).to be_nil
      end
    end
  end
end

# frozen_string_literal: true

# Hostile definition values: each one is a DefinitionError, or works and stays inert (never
# becomes code). Every class here that compiles must have no "boom" in its generated source.
RSpec.describe "Model codegen safety" do
  BOOM = %("; raise "boom"; ")

  def compiled_source(klass)
    klass.__model_compile!
    klass.__model_source.tap { |source| expect(source).not_to include("boom") }
  end

  describe "field names" do
    it "rejects quotes and newlines above attr_reader" do
      ["a\"b", "a\nb", "a'b", "a\#{b}"].each do |name|
        expect { dto { Field(Integer); attr_reader name.to_sym } }.to raise_error(NameError, /invalid attribute name/) # Ruby's own
        Adornment::Core::Pending.take_all # the Field that body never used
      end
    end

    it "rejects names that are valid in Ruby but not plain identifiers" do
      %i[A é].each do |name|
        expect { dto { Field(Integer); attr_reader name } }.to raise_error(Adornment::DefinitionError, /field name .* must match/)
      end
    end

    it "rejects hostile names defined by define_method and alias_method" do
      expect { dto { Field(Integer); define_method(:"x\"; raise 'boom' #") { 1 } } }
        .to raise_error(Adornment::DefinitionError)
      expect { dto { attr_reader :a; Field(Integer); alias_method :"y\"#", :a } }
        .to raise_error(Adornment::DefinitionError)
    end
  end

  it "never prints a class's overridden name or inspect" do
    klass = dto do
      def self.name = "X\nraise 'boom'"
      def self.inspect = "Y\"; raise 'boom'"

      Field(Integer)
      attr_reader :a
    end
    compiled_source(klass)
    expect(klass.validate("a" => 1).a).to eq(1)
  end

  it "never prints a field type's own inspect" do
    def Symbol.inspect = "Symbol\nraise 'boom'"
    klass = dto { Field(Symbol); attr_reader :s }
    compiled_source(klass)
    expect(klass.validate("s" => :x).s).to eq(:x)
  ensure
    Symbol.singleton_class.remove_method(:inspect)
  end

  describe "constraint values" do
    it "rejects objects that only pretend to be numbers" do
      fake = Object.new
      def fake.inspect = "0; raise 'boom'"
      def fake.>(_) = true
      expect { dto { Field(Integer, gt: fake) } }.to raise_error(Model::DefinitionError, /gt: must be an Integer/)
    end

    it "rejects NaN and Infinity everywhere" do
      [Float::NAN, Float::INFINITY, -Float::INFINITY].each do |bad|
        expect { dto { Field(Float, gt: bad) } }.to raise_error(Model::DefinitionError)
        expect { dto { Field(Float, default: bad) } }.to raise_error(Model::DefinitionError)
        expect { dto { Field(Float, in: [bad]) } }.to raise_error(Model::DefinitionError)
      end
    end

    it "refuses to print a number whose inspect was redefined" do
      klass = dto { Field(Float, gt: 1.5); attr_reader :f }
      # RSpec cannot stub methods of flonums: redefine Float#inspect, and restore it.
      Float.alias_method(:__spec_inspect, :inspect)
      begin
        Float.define_method(:inspect) { "1.5; raise 'boom'" }
        expect { klass.__model_compile! }.to raise_error(Model::DefinitionError, /inspect printed something that is not a literal/)
      ensure
        Float.alias_method(:inspect, :__spec_inspect)
        Float.remove_method(:__spec_inspect)
      end
      expect(1.5.inspect).to eq("1.5")
    end

    it "keeps regexps and in: members containing Ruby code inert" do
      pattern = Regexp.new("#{Regexp.escape(BOOM)}|\\Ax\\z")
      klass = dto do
        Field(String, pattern: pattern)
        attr_reader :s

        Field(String, in: [BOOM, "\#{raise 'boom'}"])
        attr_reader :t

        Field(Symbol, in: [:"a\"; raise 'boom'"])
        attr_reader :u
      end
      compiled_source(klass)
      expect(klass.validate("s" => "x", "t" => BOOM, "u" => :"a\"; raise 'boom'")).to be_a(klass)
      result = klass.validate("s" => "y", "t" => "z", "u" => :b)
      expect(codes(result)).to eq([:s] => :string_pattern_mismatch, [:t] => :literal_error, [:u] => :literal_error)
      expect(result.to_h[[:t]].message).to include(BOOM.inspect) # messages hold the text, as data
    end
  end

  it "keeps defaults containing Ruby code inert, and returns them as declared" do
    tricky = String.new("x")
    def tricky.inspect = "raise 'boom'"
    klass = dto do
      Field(String, default: BOOM)
      attr_reader :a

      Field(String, default: "\#{raise 'boom'}")
      attr_reader :b

      Field(Symbol, default: :"c\"; raise 'boom'")
      attr_reader :c

      Field(String, default: tricky)
      attr_reader :d
    end
    compiled_source(klass)
    expect(klass.validate({}).to_h).to eq(a: BOOM, b: "\#{raise 'boom'}", c: :"c\"; raise 'boom'", d: "x")
  end

  describe "the final source guard" do
    def safe?(source, names = %w[id]) = Model::Engines::Codegen::Compiler.safe_source?(source, names)

    it "allows a declared field's key literal in its three places, nothing else" do
      expect(safe?(%(v0 = input["id"]\nif v0.nil? && !input.key?("id")\n))).to be(true)
      expect(safe?(%(v0 = input.fetch("id", unset) if hash\n))).to be(true)
      expect(safe?(%(v0 = input[:id]\n), [])).to be(true)
    end

    it "rejects a quote anywhere else" do
      [
        %(x = "id"),                       # the literal outside input[...]
        %(input["other"]),                 # not a declared field
        %(input["id"] + "x"),              # a second literal next to an allowed one
        %(input["id" ]), %(input[ "id"]),  # not the exact form
        %(foo_input["id"]), %(xinput["id"]), # another receiver
        %(input.key?("id", "x")), %(input.fetch("id")), %(input.fetch("id", "x")), %(input.fetch("other", unset)),
        %(input["i d"]), %(input["id\\"]),
        %(x = 'a'), "x = `ls`", "x = %q(a)", "x = %w[a]", "x = <<~A", %(x = "\#{1}")
      ].each do |bad|
        expect(safe?(bad)).to be(false), bad
      end
    end

    it "rejects names that are not identifiers, even in the allowed places" do
      expect(safe?(%(input["a b"]), ["a b"])).to be(false)
      expect(safe?(%(input["a"]"]), ['a"'])).to be(false)
    end

    it "allows a casing's written keys only as the keys of its result Hash" do
      written = ->(source) { Model::Engines::Codegen::Compiler.safe_source?(source, [], %w[fullName ID]) }
      expect(written.(%({ "fullName" => v0, "ID" => v1 }))).to be(true)
      expect(written.(%(MODEL_TW_CAMEL[0].given({ "fullName" => v0 })))).to be(true)
      [
        %(x = "fullName"), %({ "fullName" => x }), %({ "other" => v0 }), %({"fullName" => v0}),
        %("fullName" => v0), %({ "fullName" => v0 + "x" }), %(input["fullName"])
      ].each do |bad|
        expect(written.(bad)).to be(false), bad
      end
      expect(Model::Engines::Codegen::Compiler.safe_source?(%({ "a b" => v0 }), [], ["a b"])).to be(false)
    end

    it "runs on every compilation" do
      allow(Model::Engines::Codegen::Compiler).to receive(:safe_source?).and_return(false)
      expect { dto { Field(Integer); attr_reader :a }.__model_compile! }.to raise_error(Model::DefinitionError, /safety check/)
    end

    it "runs on a casing's validators and its dump" do
      klass = dto { Field(Integer); attr_reader :user_id }
      klass.__model_compile!
      allow(Model::Engines::Codegen::Compiler).to receive(:safe_source?).and_call_original
      allow(Model::Engines::Codegen::Compiler).to receive(:safe_source?).with(anything, ["userId"], []).and_return(false)
      expect { klass.cased(:camel) }.to raise_error(Model::DefinitionError, /safety check/)

      other = dto { Field(Integer); attr_reader :account_id }
      variant = other.cased(:camel)
      allow(Model::Engines::Codegen::Compiler).to receive(:safe_source?).with(anything, ["account_id"], ["accountId"]).and_return(false)
      expect { variant.validate_to_wire("account_id" => 1) }.to raise_error(Model::DefinitionError, /safety check/)
    end
  end

  it "reserves a casing's MODEL_ constants" do
    klass = dto { Field(Integer); attr_reader :user_id }
    klass.__model_compile!
    klass.const_set(:MODEL_T_CAMEL, 1)
    expect { klass.cased(:camel) }.to raise_error(Model::DefinitionError, /MODEL_T_CAMEL; DTO classes reserve constants/)
  end

  it "reserves MODEL_ constants" do
    klass = dto { Field(Integer); attr_reader :a }
    klass.const_set(:MODEL_T, 1)
    expect { klass.__model_compile! }.to raise_error(Model::DefinitionError, /reserve constants starting with MODEL_/)
  end
end

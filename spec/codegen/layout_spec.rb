# frozen_string_literal: true

# The code generator's own layout: what its generated source contains, its table, its reserved
# constants and its allocation budgets. What a class does is the conformance suite's
# (lib/adornment/model/rspec/conformance); these are only how the codegen engine does it.
RSpec.describe "Codegen engine layout" do
  let!(:settings) do
    dto("Settings", extra: :forbid) do
      Field(String, default: "user", in: %w[user admin])
      attr_reader :role

      Field(Optional[String], default: nil)
      attr_reader :nick

      Field(Optional[Integer], default: 10, le: 100)
      attr_reader :limit

      Field(Symbol, default: -> { :fresh })
      attr_reader :tag
    end
  end

  it "defines exactly the engine methods, with every other method the model's" do
    settings.new(role: "admin")
    generated = Model::Engines::Codegen::Compiler.generated(settings).values.join.scan(/^def self\.(\w+[!?]?)/).flatten.map(&:to_sym)
    expect(generated).to match_array(Model::Engine::REQUIRED)
  end

  it "references defaults through the table, never printing them" do
    settings.__model_compile!
    table = settings.const_get(:MODEL_T)
    role = table.index { |v| v.equal?(settings.schema[:fields][0][:default]) }
    tag = table.index { |v| v.equal?(settings.schema[:fields][3][:default_factory]) }
    expect(settings.__model_source).to include("v0 = MODEL_T[#{role}]", "MODEL_FROZEN.copy(MODEL_T[#{tag}].call)")
    expect(settings.__model_source).not_to include("user")
  end

  it "compiles a trusted variant for JSON: no entry guard and no subclass copies for nested objects" do
    stub_const("JGeo", dto { Field(Float, ge: -90.0, le: 90.0); attr_reader :lat })
    place = dto("JPlace", extra: :forbid) do
      Field(String, min_length: 1)
      attr_reader :name
      Field(JGeo)
      attr_reader :geo
      Field(List[String], max_items: 3, default: [])
      attr_reader :tags
      Field(Optional[List[JGeo]], default: nil)
      attr_reader :more
    end
    source = place.__model_source
    trusted = source[/def self\.__model_json_str.*?^end$/m]
    plain = source[/def self\.__model_validate_str.*?^end$/m]
    expect(trusted).not_to include("instance_of?(::Hash)", "MODEL_INPUT", "instance_of?(::Array)", "instance_of?(::String)")
    expect(trusted).not_to match(/MODEL_T\[\d+\] === /) # no "is it an instance already" test
    expect(trusted.scan(/MODEL_T\[\d+\]\.__model_json_str\(/).size).to eq(2) # geo, and each item of more
    expect(plain).to include("instance_of?(::Hash)", "MODEL_INPUT", "instance_of?(::Array)", "instance_of?(::String)")
    expect(plain).to match(/MODEL_T\[\d+\] === /)
    expect(plain).not_to include("__model_json")
  end

  it "compiles nested classes with the parent, so their definition errors surface there" do
    broken = dto("Broken") { Field(Integer); attr_reader :i }
    broken.const_set(:MODEL_T, 1) # compiling Broken fails: the name is reserved
    parent = dto("Parent") { Field(Broken); attr_reader :b }
    expect { parent.__model_compile! }.to raise_error(Model::DefinitionError, /Broken defines MODEL_T/)
    expect(parent).not_to be_model_compiled
    expect(broken).not_to be_model_compiled
  end

  it "costs a plain Hash no allocation, and an odd one its copy" do
    klass = dto("Present", extra: :forbid) { Field(Integer); attr_reader :n }
    plain = { "n" => 1 }.freeze
    odd = Hash.new(7).update("n" => 1).freeze
    expect(allocations { klass.validate(plain) }).to eq(1)
    # the instance, the plain copy, and two for calling Hash#each_pair through bind_call
    expect(allocations { klass.validate(odd) }).to eq(4)
  end

  it "gives classes outside any cycle no depth parameter or check" do
    node = dto("Node") do
      Field(Integer)
      attr_reader :v
      Field(Optional[Node], default: nil)
      attr_reader :next
    end
    leaf = dto("Leaf") { Field(Integer); attr_reader :i }
    holder = dto("Holder") { Field(Leaf); attr_reader :leaf; Field(Node); attr_reader :node }
    [leaf, holder].each { |klass| expect(klass.__model_source).not_to include("depth") }
    expect(node.__model_source).to include("(input, depth = 0)", "if depth > 64", "(v1, depth + 1)")
  end

  it "leaves the code of classes without validators unchanged" do
    expect(dto("Plain") { Field(Integer); attr_reader :n }.__model_source).not_to include("MODEL_VALIDATORS", "b0 =")
  end

  it "keeps the generated source, and backtraces name it" do
    user = dto("User") do
      Field(Integer, gt: 0)
      attr_reader :id
      Field(String)
      attr_reader :name
    end
    source = user.__model_source
    expect(source).to be_frozen.and include("def self.__model_validate_str(input)", "allocate.__model_init(v0, v1)")
    path, line = user.singleton_class.instance_method(:__model_validate_str).source_location
    expect(path).to eq("(adornment-model) User")
    expect(source.lines[line - 1]).to start_with("def self.__model_validate_str(input)")
    path, line = user.instance_method(:__model_init).source_location
    expect([path, line]).to eq(["(adornment-model) User __model_init", 1])
  end

  it "never puts constraint values into the source" do
    klass = dto do
      Field(String, pattern: /x"; raise "boom/, in: ["\"; raise 'no'", "b"])
      attr_reader :a
    end
    expect(klass.__model_source).not_to include("boom", "raise 'no'")
    expect(codes(klass.validate("a" => "b"))).to eq([:a] => :string_pattern_mismatch)
  end
end

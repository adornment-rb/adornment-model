# frozen_string_literal: true

RSpec.describe "Model IR (the compiled schema)" do
  # What plain data may contain: values and Ruby classes a backend needs as references.
  PLAIN = [Hash, Array, Set, Symbol, String, Integer, Float, TrueClass, FalseClass, NilClass, Regexp, Proc].freeze

  def walk(value, &block)
    yield value
    case value
    when Hash then value.each { |k, v| walk(k, &block); walk(v, &block) }
    when Array then value.each { |v| walk(v, &block) }
    end
  end

  let!(:address) { dto("Address") { Field(String, pattern: /\A\d{5}\z/); attr_reader :zip } }
  let(:klass) do
    dto("User", extra: :forbid) do
      Field(Integer, gt: 0)
      attr_reader :id

      Field(String, in: %w[admin user], default: "user")
      attr_reader :role

      Field(Optional[Address], default: nil)
      attr_reader :address

      Field(Symbol, default: -> { :x })
      attr_reader :tag
    end
  end

  it "describes fields, types, constraints, defaults and config as plain data" do
    ir = klass.schema
    expect(ir[:version]).to eq(9) # an AnyOf's members are nodes (docs/ir.md, "Versions")
    expect(ir.slice(:name, :config, :recursive)).to eq(name: "User", config: { mode: :lax, extra: :forbid, keys: :string, max_depth: 64, pattern_timeout: nil, frozen: true },
                                                       recursive: false)
    expect(ir[:fields][0]).to match(name: :id, type: { kind: :integer, nullable: false, constraints: { gt: 0 }, shown: { gt: "0" }, validators: [] }, required: true,
                                    location: a_string_matching(%r{/spec/ir_spec\.rb:\d+\z}))
    expect(ir[:fields][1]).to include(type: { kind: :string, nullable: false, constraints: { in: Set["admin", "user"] }, shown: { in: "'admin' or 'user'" }, validators: [] },
                                      default: "user", required: false)
    expect(ir[:fields][2]).to include(type: { kind: :dto, nullable: true, class: address, constraints: {}, shown: {}, validators: [] }, default: nil)
    expect(ir[:fields][3][:default_factory]).to be_a(Proc)
  end

  it "is deep-frozen and holds nothing but plain data and the nested DTO classes" do
    walk(klass.schema) do |value|
      expect(value).to be_frozen unless value.is_a?(Proc) || value.is_a?(Class)
      expect(PLAIN.any? { |type| value.is_a?(type) } || (value.is_a?(Class) && Model.model?(value))).to be(true), value.inspect
    end
  end

  it "carries nothing of an engine's" do
    flat = []
    walk(klass.schema) { |value| flat << value }
    expect(flat.select { |value| value.class.name.to_s.start_with?("Adornment::Model::Engines") }).to be_empty
    expect(flat.grep(Module).reject { |m| m.is_a?(Class) && Model.model?(m) }).to be_empty # no coercer modules
    expect(flat.grep(Set)).to all(be_frozen.and(satisfy { |set| set.all?(&:frozen?) })) # in: is final
    expect(flat.grep(String).grep(/MODEL_|%<|__model/)).to be_empty
  end

  it "is the compiler's only input: only the IR builder reads the annotations" do
    sources = Dir[File.join(LIB, "adornment/model/**/*.rb")].to_h { |f| [File.basename(f), File.read(f)] }
    readers = sources.select { |_, text| text.include?("own_annotations_for") }.keys
    expect(readers).to eq(["ir.rb"])
    codegen = Dir[File.join(LIB, "adornment/model/engines/codegen/**/*.rb")]
    expect(codegen.size).to be > 15
    codegen.each { |file| expect(File.read(file)).not_to match(/\bfield\.(type|default|optional|constraints)\b/), file }
  end
  it "holds an AnyOf's members as ordinary nodes, no adapter and no class made for them" do
    either = dto("Either", pattern_timeout: 0.5) do
      Field(AnyOf[String, Address, List[AnyOf[Integer, Date], in: [1, 2]], Map[Key[String, max_length: 3], Time, format: :unix, ge: Time.at(0)]])
      attr_reader :one
      Field(Address)
      attr_reader :two
    end
    ir = either.schema
    walk(ir) do |value|
      expect(value).to be_frozen unless value.is_a?(Class)
      expect(PLAIN.any? { |type| value.is_a?(type) } || value.equal?(address) || value.is_a?(Time)).to be(true), value.inspect
    end
    text, model, list, map = ir[:fields][0][:type][:members]
    expect(text).to eq(kind: :string, nullable: false, constraints: {}, shown: {}, validators: [])
    expect(model).to eq(ir[:fields][1][:type]) # as the same type is anywhere else
    expect(list).to include(kind: :list, item: include(kind: :any_of, constraints: { in: Set[1, 2] }))
    expect(list[:item][:members].map { |member| member[:kind] }).to eq(%i[integer date])
    expect(map).to include(kind: :map, key: include(constraints: { max_length: 3 }), value: include(format: [:unix], constraints: { ge: Time.at(0) }))
  end
end

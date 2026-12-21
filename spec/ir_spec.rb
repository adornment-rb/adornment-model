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
    expect(ir[:version]).to eq(8) # kind :any_of, `key:` and Unset (docs/ir.md, "Versions")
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

  it "carries no Ruby-codegen details" do
    flat = []
    walk(klass.schema) { |value| flat << value }
    expect(flat.grep(Model::Engines::Codegen::Emitters::Scalar)).to be_empty
    expect(flat.grep(Module).reject { |m| m.is_a?(Class) && Model.model?(m) }).to be_empty # no coercer modules
    expect(flat.grep(Set)).to all(be_frozen.and(satisfy { |set| set.all?(&:frozen?) })) # in: is final
    expect(flat.grep(String).grep(/MODEL_|%<|__model/)).to be_empty
  end

  it "is the compiler's only input: only the IR builder reads the annotations" do
    sources = Dir[File.join(LIB, "adornment/model/**/*.rb")].to_h { |f| [File.basename(f), File.read(f)] }
    readers = sources.select { |_, text| text.include?("own_annotations_for") }.keys
    expect(readers).to eq(["ir.rb"])
    expect(sources.fetch("compiler.rb")).not_to match(/\bfield\.(type|default|optional|constraints)\b/)
  end
end

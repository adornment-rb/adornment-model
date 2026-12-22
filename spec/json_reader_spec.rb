# frozen_string_literal: true

# The hook a gem with a JSON reader uses (adornment-model-native has one). The reader here is a fake.
RSpec.describe "Model.json_reader" do
  # A reader that knows the texts it is told, and counts.
  let(:reader) do
    Class.new do
      attr_reader :built, :read, :answers

      def initialize = (@built, @read, @answers = [], [], {})

      def build(klass)
        @built << klass
        return if klass.schema[:fields].any? { |field| field[:type][:kind] == :any }

        own = self
        Object.new.tap { |each| each.define_singleton_method(:read) { |source| own.read << source; own.answers[source] } }
      end
    end.new
  end

  around do |example|
    before = Model.json_reader
    example.run
  ensure
    Model.json_reader = before
  end

  def user = dto { Field(Integer, gt: 0); attr_reader :id }

  it "is nil unless a gem sets it, and validate_json is then the class's own method" do
    skip "a reader is loaded" if Model.json_reader
    klass = user
    klass.validate_json('{"id":1}')
    expect(klass.singleton_class.method_defined?(:__model_parse_json, false)).to be(false)
  end

  it "asks the reader first, and reads what it gives up on as always" do
    Model.json_reader = reader
    klass = user
    known = klass.new(id: 7)
    reader.answers["known"] = known
    expect(klass.validate_json("known")).to equal(known)
    expect(klass.validate_json!("known")).to equal(known)
    expect(klass.validate_json('{"id":1}')).to eq(klass.new(id: 1))
    expect(error_list(klass.validate_json('{"id":0}'))).to eq([[[:id], :greater_than]])
    expect { klass.validate_json!("{") }.to raise_error(Model::ValidationError)
    expect(reader.read).to eq(["known", "known", '{"id":1}', '{"id":0}', "{"])
  end

  it "builds a class's reader once, on its first validate_json" do
    Model.json_reader = reader
    klass = user
    klass.validate("id" => 1)
    expect(reader.built).to be_empty
    gate = Queue.new
    threads = Array.new(8) { Thread.new { gate.pop; klass.validate_json('{"id":1}').id } }
    8.times { gate << true }
    expect(threads.map(&:value)).to all(eq(1))
    expect(reader.built).to eq([klass])
  end

  it "leaves a class the reader has nothing for as it was" do
    Model.json_reader = reader
    klass = dto { Field(Any); attr_reader :any }
    2.times { expect(klass.validate_json('{"any":[1]}').any).to eq([1]) }
    expect(reader.built).to eq([klass])
    expect(reader.read).to be_empty
  end

  it "builds a subclass a reader of its own" do
    Model.json_reader = reader
    parent = user
    child = Class.new(parent) { Field(String, default: "x"); attr_reader :name }
    parent.validate_json("{}")
    expect(child.validate_json('{"id":1}')).to be_an_instance_of(child)
    expect(reader.built).to eq([parent, child])
  end

  it "builds every reader at boot with compile_all!" do
    klass = user
    any = dto { Field(Any); attr_reader :any }
    allow(Model).to receive(:classes).and_return([klass, any])
    Model.json_reader = reader
    2.times { Model.compile_all! }
    expect(reader.built).to eq([klass, any])
    expect(any.validate_json('{"any":1}').any).to eq(1)
    expect(reader.built.size).to eq(2)
  end

  it "changes nothing for a class compiled before it was set, compile_all! included" do
    Model.json_reader = nil
    known = user
    any = dto { Field(Any); attr_reader :any }
    [known, any].each { |klass| klass.validate({}) }
    allow(Model).to receive(:classes).and_return([known, any])
    Model.json_reader = reader
    Model.compile_all!
    expect(reader.built).to be_empty
    expect(known.validate_json('{"id":1}').id).to eq(1)
    expect(any.validate_json('{"any":1}').any).to eq(1)
  end

  it "stays the one a class was compiled with when another is set, or none" do
    Model.json_reader = reader
    klass = user
    klass.validate({})
    Model.json_reader = nil
    expect(klass.validate_json('{"id":1}').id).to eq(1)
    expect(reader.built).to eq([klass])
    expect(reader.read).to eq(['{"id":1}'])
  end

  it "is asked by the model's validate_json that a class's own calls with super" do
    Model.json_reader = reader
    klass = user
    def klass.validate_json(source) = [super]
    known = klass.new(id: 7)
    reader.answers["known"] = known
    2.times { expect(klass.validate_json("known")).to match([equal(known)]) }
    expect(klass.validate_json('{"id":1}')).to eq([klass.new(id: 1)])
    expect(reader.built).to eq([klass])
  end
end

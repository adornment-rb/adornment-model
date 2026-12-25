# frozen_string_literal: true

# How an AnyOf's members get from the schema to the validators ({AnyOf::Reader}). What an AnyOf
# accepts is the conformance suite's.
RSpec.describe Adornment::Model::AnyOf::Reader do
  # Not linear in time, so it needs a timeout.
  backtracking = /\A(a|a)*\1\z/

  def member_nodes(klass) = klass.schema[:fields][0][:type][:members]

  it "is built once for a node, whichever methods ask for it" do
    klass = dto { Field(AnyOf[String, Integer]); attr_reader :v }
    node = klass.schema[:fields][0][:type]
    allow(Model::Engine).to receive(:value_validator).and_call_original
    reader = Model::Coerce.for(node, :lax, false)
    expect([Model::Coerce.for(node, :strict, true), Model::Coerce.for(node, :lax, false, casing: :declared)]).to all(equal(reader))
    klass.new(v: 1) # generates the methods for Symbol keys
    klass.validate_to_h("v" => 1)
    expect(Model::Engine).not_to have_received(:value_validator)
    Model::Coerce.for(node, :lax, false, casing: :camel)
    expect(Model::Engine).to have_received(:value_validator).twice # a casing's: one per member
  end

  it "keeps working after a GC drops the schema's weak reference to it" do
    klass = dto { Field(AnyOf[Integer, List[Integer]]); attr_reader :v }
    klass.__model_compile!
    GC.start(full_mark: true, immediate_sweep: true)
    expect([klass.validate("v" => [1]).v, klass.new(v: 2).v, klass.validate("v" => "1").errors.map(&:code)]).to eq([[1], 2, [:union_type]])
  end

  it "gives a member's pattern the class's pattern_timeout:" do
    klass = dto(pattern_timeout: 0.25) { Field(AnyOf[Integer, List[String, pattern: backtracking]]); attr_reader :v }
    expect { klass.__model_compile! }.not_to output.to_stderr
    expect(member_nodes(klass)[1][:item][:constraints][:pattern].timeout).to eq(0.25)
  end

  it "warns once, naming the field, for a member's pattern that has no timeout" do
    line = __LINE__ + 1
    klass = dto("EitherUnbounded") { Field(AnyOf[Integer, List[String, pattern: backtracking]]); attr_reader :v }
    expect { klass.new(v: 1) }.to output(/\A\S+:#{line}: warning: EitherUnbounded#v \(each item\): pattern [^\n]*\n\z/).to_stderr
  end

  it "refuses validate: inside a member at the Field line: the member is read without the class that has the method" do
    [[Model::List[String, validate: :up], "List"], [Model::Map[Model::Key[String, validate: :up], Integer], "Key"], [Model::List[Model::List[String, validate: :up]], "List of List"]].each do |type, label|
      line = __LINE__ + 1
      expect { Model::Field.new(Model::AnyOf[Integer, type]) }
        .to raise_error(Model::DefinitionError, /any_of_spec\.rb:#{line}: AnyOf\[.*\]: validate: does not work inside an AnyOf; write Validates/), label
    end
  end

  it "answers `node` on a member with the member itself, as adornment-api 0.1 reads it" do
    klass = dto(pattern_timeout: 1) do
      Field(AnyOf[String, Boolean, Time, List[Date, ge: Date.new(2020)], List[String, pattern: backtracking, in: %w[a aa]], Map[Integer, Float, gt: 1.5], List[AnyOf[Integer, Symbol]]])
      attr_reader :v
    end
    nodes = member_nodes(klass)
    expect(nodes.map(&:node)).to match(nodes.map { |node| equal(node) })
    expect(nodes.last[:item][:members].map { |member| member.node[:kind] }).to eq(%i[integer symbol])
  end

  # A Date is text in JSON, and a class has a method of its own for what JSON.parse gives.
  it "is one of up to three for a node whose types JSON writes in another way or that has a class" do
    dto("EitherEvent", mode: :strict) { Field(Date); attr_reader :on }
    klass = dto { Field(AnyOf[Integer, Date, EitherEvent]); attr_reader :v }
    node = klass.schema[:fields][0][:type]
    lax, json, strict = [[:lax, false], [:lax, true], [:strict, false]].map { |mode, from_json| Model::Coerce.for(node, mode, from_json) }
    expect([lax, json, strict].uniq(&:object_id).size).to eq(3)
    expect(Model::Coerce.for(node, :strict, true)).to equal(json)
    expect([lax, json, strict].map { |reader| reader.coerce("2026-10-25") }).to eq([Date.new(2026, 10, 25), Date.new(2026, 10, 25), Model::INVALID])
  end

  # Not in the conformance suite: spec/conformance/validate_to_h_spec.rb reads the inputs of its examples again.
  it "keeps no result of classes that contain each other for the next call, also after a validator raised" do
    %i[codegen rules plain].each do |engine|
      raising = false
      both = %w[KeptAnd KeptOr].map { |name| dto(name, engine: engine) }
      both.each do |klass|
        klass.class_eval do
          Field(List[AnyOf[Integer, KeptAnd, KeptOr]]); attr_reader :all_items
          Validates(:all_items)
          define_singleton_method(:checked) { |value| raising ? raise(NoMemoryError) : value }
        end
      end
      inmost = { "all_items" => [1] }
      input = 4.times.inject(inmost) { |inner, _| { "all_items" => [inner] } }
      expect(both[0].validate(input)).to be_a(both[0])
      inmost["all_items"][0] = "x"
      expect(both[0].validate(input)).to be_failure
      raising = true
      inmost["all_items"][0] = 1
      expect { both[0].validate(input) }.to raise_error(NoMemoryError)
      raising = false
      expect(both[0].validate(input)).to be_a(both[0])
      expect(Thread.current.keys.grep(/any_of/).to_h { |key| [key, Thread.current[key]] }.values - [nil, 0]).to eq([])
    end
  end
end

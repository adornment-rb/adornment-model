# frozen_string_literal: true

require "adornment/model/rspec/random_schemas"

RSpec.describe Model::RandomSchemas do
  # Declares schemas, children, inputs (which declare the instances' classes) and validates them.
  def exercise(gen, count)
    count.times do
      config, fields = gen.schema
      klass = gen.model_class(config, fields)
      own_config, own, = gen.child_schema(config, fields)
      child = gen.model_class(own_config, own, parent: klass)
      gen.redefine_validator(klass, child)
      5.times { klass.validate(gen.input(fields, config[:keys])) }
    end
    gen.classes
  end

  it "uses only the features it is given, every class it makes included" do
    random = Random.new(20_261_024)
    used = Hash.new(0)
    40.times do
      features = (Model::IR::FEATURES - described_class::NEVER_DRAWN).select { random.rand < 0.5 }
      exercise(described_class.new(Random.new(random.rand(1_000_000)), features: features), 15).each do |klass|
        ir = Model::IR.build(klass, warn: false)
        expect(ir[:features] - features).to eq([]), "#{features} gave #{ir[:features]}"
        ir[:features].each { |feature| used[feature] += 1 }
      end
    end
    expect(used.keys).to match_array(Model::IR::FEATURES - described_class::NEVER_DRAWN - [:recursive]) # it never declares recursive classes
  end

  it "makes feature-free classes with features: []" do
    classes = exercise(described_class.new(Random.new(7), features: []), 60)
    expect(classes.map { |klass| Model::IR.build(klass, warn: false)[:features] }.uniq).to eq([[]])
  end

  it "gives some fields and classes a description, and takes no random number for it" do
    schemas = exercise(described_class.new(Random.new(7)), 6).map { |klass| Model::IR.build(klass, warn: false) }
    keywords = schemas.flat_map { |ir| ir[:fields].flat_map { |field| field.keys & Model::Schema::Documentation::KEYWORDS } }
    expect(keywords.uniq).to match_array(Model::Schema::Documentation::KEYWORDS)
    expect(schemas.partition { |ir| ir.key?(:description) }).to all(satisfy { |part| part.size > 3 })

    with, without = Array.new(2) { Random.new(7) }
    exercise(described_class.new(with), 6)
    stub_const("#{described_class}::DOCUMENTATION", [{}])
    expect(exercise(described_class.new(without), 6).none?(&:model_description)).to be(true)
    expect(with).to eq(without) # the same state after the same schemas and inputs
  end

  it "refuses a feature the IR does not have" do
    expect { described_class.new(Random.new(1), features: %i[lists colour]) }.to raise_error(ArgumentError, /unknown features: \[:colour\]/)
  end
end

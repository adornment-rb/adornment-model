# frozen_string_literal: true

# A class of each engine inside a class of each engine, on every entry point: whatever engines an
# application mixes, it gets what the plain engine inside the plain engine gives. (The conformance suite
# and the fuzz run one engine at a time; spec/rules covers `validate` and `validate_to_h` for `:rules`.)
RSpec.describe "Engines together" do
  engines = %i[codegen rules plain]

  def build(outer_engine, inner_engine)
    inner = dto("Inner", engine: inner_engine, mode: :strict, extra: :forbid) do
      Field(String, min_length: 1)
      attr_reader :name

      Field(List[String], default: [])
      attr_reader :tag_names
    end
    dto("Outer", engine: outer_engine) do
      Field(Integer)
      attr_reader :id

      Field(inner)
      attr_reader :one_inner

      Field(List[inner])
      attr_reader :many

      Field(Map[String, inner])
      attr_reader :by_name

      Field(AnyOf[Integer, inner], default: 0)
      attr_reader :either
    end
  end

  let(:inputs) do
    [
      { "id" => "1", "one_inner" => { "name" => "a", "tag_names" => %w[x y] }, "many" => [{ "name" => "b" }], "by_name" => { "some_key" => { "name" => "c" } }, "either" => { "name" => "d" } },
      { "id" => "x", "one_inner" => { "name" => 1, "tag_names" => [1, nil] }, "many" => [{ "name" => "" }, 3], "by_name" => { "k" => { "name" => nil }, 1 => {} }, "either" => { "name" => "" } },
      { "id" => 1, "one_inner" => nil, "many" => nil, "by_name" => nil, "either" => nil },
      { "id" => 1, "one_inner" => { "name" => "a", "more" => 1 }, "many" => [], "by_name" => {}, "more" => 1 }
    ]
  end
  # The same inputs as application objects: built once, for errors hold them.
  let(:objects) do
    inputs.map do |input|
      Struct.new(*input.keys.map(&:to_sym)).new(*input.values.map { |value| value.is_a?(Hash) && value.key?("name") ? Struct.new(*value.keys.map(&:to_sym)).new(*value.values) : value })
    end
  end

  # Every entry point's result for every input, as data: an instance by its `to_h`, a Failure by its
  # errors with their inputs, a raise by its class.
  def results(klass)
    shown = lambda do |&call|
      result = call.call
      case result
      when Model::Failure then result.errors.map { |error| [error.path, error.code, error.message, error.input] }
      when Model::InstanceMethods then [:instance, result.to_h, result.to_wire, result.to_json]
      else result
      end
    rescue Model::ValidationError => e
      [:raised, e.errors.map { |error| [error.path, error.code] }]
    end
    camel = klass.cased(:camel)
    recase = ->(value) { value.is_a?(Hash) ? value.to_h { |key, item| [key.is_a?(String) ? Model::Casing.convert(key, :camel) : key, recase.(item)] } : (value.is_a?(Array) ? value.map(&recase) : value) }
    inputs.zip(objects).flat_map do |input, object|
      text = JSON.generate(input)
      cased = recase.(input)
      [
        shown.() { klass.validate(input) }, shown.() { klass.validate!(input) }, shown.() { klass.validate_to_h(input) },
        shown.() { klass.validate_json(text) }, shown.() { klass.validate_json!(text) },
        shown.() { klass.validate_attributes(object) }, shown.() { klass.validate_attributes_to_h(object) },
        shown.() { klass.new(**input.transform_keys(&:to_sym)) },
        shown.() { camel.validate(cased) }, shown.() { camel.validate_to_wire(cased) }, shown.() { camel.validate_json(JSON.generate(cased)) },
        shown.() { camel.validate_attributes_to_wire(object) }
      ]
    end
  end

  engines.product(engines).each do |outer, inner|
    next if outer == :plain && inner == :plain

    it "gives a #{inner} class inside a #{outer} class the plain engine's results on every entry point" do
      expected = results(build(:plain, :plain))
      actual = results(build(outer, inner))
      expect(actual.size).to eq(inputs.size * 12)
      actual.zip(expected).each_with_index { |(got, want), i| expect([i, got]).to eq([i, want]) }
      expect(actual.count { |result| result.is_a?(Array) && result.first == :instance }).to be >= 4
    end
  end
end

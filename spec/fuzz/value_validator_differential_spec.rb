# frozen_string_literal: true

require "adornment/model/rspec/random_schemas"

# Each engine's validator of one value outside any class ({Engine.value_validator}: a TypeAdapter's,
# and an AnyOf member's) against a field of the same type in a class: on random types and values, the
# same stored value (its classes and frozenness included) or the same errors, their paths less the
# field's name. The class is the default engine's. SEED=<n> picks another seed, SEED=random a new one.
RSpec.describe "Value validators vs a class's field (differential)" do
  seed = ENV.fetch("SEED", "20261222") == "random" ? Random.new_seed % 1_000_000 : Integer(ENV.fetch("SEED", "20261222"))
  schemas = Integer(ENV.fetch("SCHEMAS", "300"))
  inputs = Integer(ENV.fetch("INPUTS", "40"))
  engines = { codegen: Model::Engines::Codegen::Engine, rules: Model::Engines::Rules::Engine, plain: Model::Engines::Plain::Engine }
  config = ->(mode) { Model::DEFAULT_CONFIG.with(mode: mode).to_h.except(:engine) }

  def described(value)
    case value
    when Model::InstanceMethods then [value.class, value.frozen?, Model::RandomSchemas.values(value).transform_values { |v| described(v) }]
    when Array then [Array, value.frozen?, value.map { |v| described(v) }]
    when Hash then [Hash, value.frozen?, value.map { |k, v| [k, described(v)] }]
    when Float then [Float, value.nan? ? :nan : value]
    else [value.class, value.frozen?, value]
    end
  end

  def errors(list, drop) = list.map { |e| [e.path.drop(drop), e.code, e.message, e.ctx, described(e.input)] }

  # @param drop [Integer] how much of an error's path is the field's
  def outcome(result, drop = 0)
    return [:error, errors(result.errors, drop)] if result.is_a?(Model::Failure)

    [:ok, described(drop.zero? ? result : result.v0)]
  end

  # One-field classes, each with values to try; without the types that call the class's validators.
  def one_field_classes(gen, schemas, inputs)
    schemas.times do
      settings, fields = gen.schema
      fields.each do |_, type, constraints, options|
        field = [:v0, type, constraints, options]
        klass = gen.model_class({ mode: settings[:mode] || :lax }, [field])
        node = klass.schema[:fields][0]
        next if node[:validators] || Model::IR.nodes(node[:type]).any? { |each| !each[:validators].empty? }

        values = Array.new(inputs) { gen.input([field], :string) }.filter_map { |input| [input["v0"]] if input.instance_of?(Hash) && input.key?("v0") }.map(&:first)
        yield klass, node[:type], values
      end
    end
  end

  # @return [Array<Class>] the classes in a class's fields, at any depth
  def nested_classes(klass) = Model::IR.nested(klass.schema, members: true).flat_map { |each| [each, *nested_classes(each)] }

  it "gives a field's result for every value, also in a casing (SEED=#{seed})" do
    compared = Hash.new(0)
    one_field_classes(Model::RandomSchemas.new(Random.new(seed)), schemas, inputs / 4) do |klass, node, values|
      %i[declared kebab].each do |casing|
        begin
          whole = klass.cased(casing)
        rescue ArgumentError
          next # a nested class reads Symbol keys
        end
        validators = engines.transform_values { |engine| engine.value_validator(node, config.(klass.model_config.mode), casing) }
        values.each do |value|
          expected = outcome(whole.validate({ "v0" => value }), 1)
          validators.each do |name, validator|
            got = outcome(validator.validate(value))
            raise "SEED=#{seed}: #{name} #{casing} #{node.inspect}\nvalue: #{value.inspect}\nfield: #{expected.inspect}\nvalue: #{got.inspect}" unless got == expected
          end
          compared[[casing, expected.first]] += 1
        end
      end
    end
    expect(compared.keys).to match_array(%i[declared kebab].product(%i[ok error]))
    expect(compared.values).to all(be > schemas / 4)
    warn "value validators: #{compared}" if ENV["FUZZ_STATS"]
  end

  it "agrees between the engines on an AnyOf of random types (SEED=#{seed})" do
    default = Model.default_engine
    compared = Hash.new(0)
    members = []
    one_field_classes(Model::RandomSchemas.new(Random.new(seed + 1)), schemas, inputs / 4) do |klass, node, values|
      next if node[:nullable]

      members << [Model::IR.declared(klass)[:v0][1].type, values]
    end
    members.each_slice(2) do |(first, some), (second, others)|
      next unless second

      validators = engines.keys.map { |engine| (Model.default_engine = engine) && Model::TypeAdapter[Model::AnyOf[first, second]] }
      [*some, *others].each do |value|
        results = engines.keys.zip(validators.map { |validator| outcome(validator.validate(value)) }).to_h
        raise "SEED=#{seed + 1}: AnyOf[#{first.inspect}, #{second.inspect}]\nvalue: #{value.inspect}\n#{results.map { |name, result| "#{name}: #{result.inspect}" }.join("\n")}" unless results.values.uniq.size == 1

        compared[results[:plain].first] += 1
      end
    end
    expect(compared.values_at(:ok, :error)).to all(be > schemas / 4)
    warn "AnyOf: #{compared}" if ENV["FUZZ_STATS"]
  ensure
    Model.default_engine = default
  end

  it "gives a field's result for every value that JSON.parse returned, also in a casing (SEED=#{seed})" do
    compared = Hash.new(0)
    one_field_classes(Model::RandomSchemas.new(Random.new(seed + 2)), schemas, inputs / 4) do |klass, node, values|
      values = values.filter_map do |value|
        JSON.parse(Model::JSONOutput.generate([value]))
      rescue JSON::JSONError, EncodingError
        nil # NaN, broken text: not JSON
      end
      %i[declared kebab].each do |casing|
        begin
          whole = klass.cased(casing)
        rescue ArgumentError
          next # a nested class reads Symbol keys
        end
        validators = engines.transform_values { |engine| engine.value_validator(node, config.(klass.model_config.mode), casing, json: true) }
        values.each do |(value)|
          expected = outcome(whole.send(:json, { "v0" => value }), 1)
          validators.each do |name, validator|
            got = outcome(validator.validate(value))
            raise "SEED=#{seed}: #{name} #{casing} #{node.inspect}\nvalue: #{value.inspect}\nfield: #{expected.inspect}\nvalue: #{got.inspect}" unless got == expected
          end
          compared[[casing, expected.first]] += 1
        end
      end
    end
    expect(compared.keys).to match_array(%i[declared kebab].product(%i[ok error]))
    expect(compared.values).to all(be > schemas / 4)
  end

  # In a class of each mode, as a value and from JSON. The two are the same but for strict classes, the field's own or
  # one inside a type: they read more from JSON, so it is taken wherever the value is.
  it "agrees between the engines on an AnyOf field, also from JSON (SEED=#{seed})" do
    compared = Hash.new(0)
    members = []
    one_field_classes(Model::RandomSchemas.new(Random.new(seed + 2)), schemas / 4, inputs / 4) do |klass, node, values|
      members << [Model::IR.declared(klass)[:v0][1].type, values] unless node[:nullable]
    end
    members.each_slice(2) do |(first, some), (second, others)|
      next unless second

      %i[lax strict].each do |mode|
        classes = engines.keys.to_h do |engine|
          klass = Class.new { include Adornment::Model[mode: mode, engine: engine] }
          klass.class_eval { Field(Model::AnyOf[first, second, Date, Float]); attr_reader :v0 }
          [engine, klass]
        end
        strict = mode == :strict || nested_classes(classes[:plain]).any? { |klass| klass.model_config.mode == :strict }
        [*some, *others, "2026-10-25", 7].each do |value|
          source, document = begin
            JSON.generate({ "v0" => value }).then { |text| [text, JSON.parse(text, allow_duplicate_key: false)] }
          rescue JSON::JSONError, EncodingError
            next # NaN, Infinity, text JSON.generate refuses; a map's 1 and "1", one key twice (json 2 writes it)
          end
          results = classes.to_h { |name, klass| [name, [outcome(klass.validate(document), 1), outcome(klass.validate_json(source), 1)]] }
          given, read = results[:plain]
          same = results.values.uniq.size == 1 && (strict ? given.first == :error || read.first == :ok : given == read)
          raise "SEED=#{seed + 2}: #{mode} AnyOf[#{first.inspect}, #{second.inspect}, Date, Float]\nsource: #{source}\n#{results.map { |name, result| "#{name}: #{result.inspect}" }.join("\n")}" unless same

          compared[[mode, given.first, read.first]] += 1
        end
      end
    end
    warn "AnyOf from JSON: #{compared}" if ENV["FUZZ_STATS"]
    expect(compared.values_at([:lax, :ok, :ok], [:lax, :error, :error], [:strict, :ok, :ok], [:strict, :error, :ok], [:strict, :error, :error])).to all(be > schemas / 20)
  end
end

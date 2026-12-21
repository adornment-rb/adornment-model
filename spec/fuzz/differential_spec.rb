# frozen_string_literal: true

require "adornment/model/rspec/random_schemas"
require "json"

# The code generator against the reference engine, on random schemas and inputs: every result
# must be the same, an instance with the same values (classes compared by their place in the
# order each side made them) or a Failure with the same errors, codes, paths, messages, ctx and
# inputs (labelled the same way), in the same order; to_h too.
#
# Each declaration is built twice, by two generators seeded alike and run in lockstep, one naming
# engine: :codegen, the other :plain; so are the inputs (an input may hold an instance of one
# side's class). The seed is fixed (so CI runs the same cases every time); SEED=<n> picks another,
# SEED=random a new one (printed in the example name), e.g. nightly:
#   SEED=random SCHEMAS=1000 bundle exec rspec spec/fuzz/differential_spec.rb
RSpec.describe "Codegen engine vs plain engine (differential)" do
  seed = ENV.fetch("SEED", "20261023") == "random" ? Random.new_seed % 1_000_000 : Integer(ENV.fetch("SEED", "20261023"))
  schemas = Integer(ENV.fetch("SCHEMAS", "300"))
  inputs = Integer(ENV.fetch("INPUTS", "40"))

  # Two generators from one seed, one per engine.
  def sides(seed) = %i[codegen plain].map { |engine| Model::RandomSchemas.new(Random.new(seed), engine: engine) }

  # A result as data both engines must agree on: values with classes replaced by their labels,
  # or the full error list.
  def outcome(gen, result)
    return [:error, errors(gen, result.errors)] if result.is_a?(Model::Failure)

    [:ok, labelled(gen, result), result.to_h]
  end

  def labelled(gen, value)
    case value
    when Model::InstanceMethods then [:dto, gen.label(value.class), Model::RandomSchemas.values(value).transform_values { |v| labelled(gen, v) }]
    when Array then [:list, value.frozen?, value.map { |v| labelled(gen, v) }]
    when Hash then [:map, value.frozen?, value.map { |k, v| [k, labelled(gen, v)] }]
    when Float then [Float, value.frozen?, value.nan? ? :nan : value]
    else [value.class, value.frozen?, value]
    end
  end

  def errors(gen, list) = list.map { |e| [e.path, e.code, e.message, e.ctx, labelled(gen, e.input)] }

  # The outcome of a call that raises ValidationError for invalid input.
  def attempt(gen)
    outcome(gen, yield)
  rescue Model::ValidationError => e
    [:raised, e.message, errors(gen, e.errors)]
  end

  def agree!(seed, what, codegen, plain)
    return if codegen == plain

    raise "SEED=#{seed}: #{what}\ncodegen: #{codegen.inspect}\nplain:   #{plain.inspect}"
  end

  it "returns the same result for every input (SEED=#{seed})" do
    a, b = sides(seed)
    compared = Hash.new(0)
    schemas.times do
      config, fields = a.schema
      _, fields_b = b.schema
      klass_a = a.model_class(config, fields)
      klass_b = b.model_class(config, fields_b)
      inputs.times do
        input_a = a.input(fields, config[:keys])
        input_b = b.input(fields_b, config[:keys])
        result_a = klass_a.validate(input_a)
        result_b = klass_b.validate(input_b)
        agree!(seed, "#{config.inspect} #{fields.inspect}\ninput: #{input_a.inspect}", outcome(a, result_a), outcome(b, result_b))
        compared[result_a.failure? ? :invalid : :valid] += 1
      end
    end
    expect(compared.values.sum).to eq(schemas * inputs)
    expect(compared.values_at(:valid, :invalid)).to all(be > schemas) # neither side of the comparison is vacuous
    warn "differential: #{compared}" if ENV["FUZZ_STATS"]
  end

  it "agrees for subclasses, whichever compiles first (SEED=#{seed})" do
    a, b = sides(seed + 1)
    compared = 0
    (schemas / 2).times do
      config, fields = a.schema
      _, fields_b = b.schema
      parents = [a.model_class(config, fields), b.model_class(config, fields_b)]
      compile_parent_first = a.random.rand < 0.5
      b.random.rand
      parents.each(&:__model_compile!) if compile_parent_first
      own_config, own, all = a.child_schema(config, fields)
      _, own_b, all_b = b.child_schema(config, fields_b)
      children = [a.model_class(own_config, own, parent: parents[0]), b.model_class(own_config, own_b, parent: parents[1])]
      a.redefine_validator(parents[0], children[0])
      b.redefine_validator(parents[1], children[1])
      inputs.times do
        [[children, [all, all_b]], [parents, [fields, fields_b]]].each do |(klass_a, klass_b), (declared_a, declared_b)|
          input_a = a.input(declared_a, config[:keys])
          input_b = b.input(declared_b, config[:keys])
          agree!(seed + 1, "#{config.inspect} #{fields.inspect} / #{own.inspect}\ninput: #{input_a.inspect}",
                 outcome(a, klass_a.validate(input_a)), outcome(b, klass_b.validate(input_b)))
          compared += 1
        end
      end
    end
    expect(compared).to eq(schemas / 2 * inputs * 2)
  end

  it "agrees on validate_json, new and validate! (SEED=#{seed})" do
    a, b = sides(seed + 2)
    compared = 0
    schemas.times do
      config, fields = a.schema
      _, fields_b = b.schema
      klasses = [a.model_class(config, fields), b.model_class(config, fields_b)]
      # Compiled now: which inputs reach validate_json first depends on the json gem (what
      # JSON.generate refuses), and the golden file records classes in compilation order.
      klasses.each(&:schema)
      inputs.times do
        input_a = a.input(fields, :string)
        b.input(fields_b, :string)
        source = begin
          JSON.generate(input_a)
        rescue JSON::GeneratorError, Encoding::UndefinedConversionError, EncodingError
          next # NaN, Infinity, text JSON.generate refuses
        end
        results = klasses.zip([a, b]).map { |klass, gen| outcome(gen, klass.validate_json(source)) }
        agree!(seed + 2, "validate_json #{config.inspect} #{fields.inspect}\nsource: #{source}", *results)
        begin
          symbols = JSON.parse(source, symbolize_names: true)
          parsed = JSON.parse(source, symbolize_names: config[:keys] == :symbol)
        rescue JSON::ParserError
          next # duplicate keys (a map's 1 and "1"): json 3 refuses them, validate_json said so above
        end
        raised = klasses.zip([a, b]).map do |klass, gen|
          [(attempt(gen) { klass.new(**symbols) } if symbols.is_a?(Hash)), attempt(gen) { klass.validate!(parsed) }]
        end
        agree!(seed + 2, "new / validate! #{config.inspect} #{fields.inspect}\nsource: #{source}", *raised)
        compared += 1
      end
    end
    expect(compared).to be > schemas * inputs / 2
  end
end

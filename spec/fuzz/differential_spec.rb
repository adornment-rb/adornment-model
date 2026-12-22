# frozen_string_literal: true

require "adornment/model/rspec/random_schemas"
require "json"

# Each engine against the reference engine (plain), on random schemas and inputs: every result
# must be the same, an instance with the same values (classes compared by their place in the
# order each side made them) or a Failure with the same errors, codes, paths, messages, ctx and
# inputs (labelled the same way), in the same order; to_h too.
#
# Each declaration is built twice, by two generators seeded alike and run in lockstep, one naming
# the engine, the other :plain; so are the inputs (an input may hold an instance of one
# side's class). The seed is fixed (so CI runs the same cases every time); SEED=<n> picks another,
# SEED=random a new one (printed in the example name), e.g. nightly:
#   SEED=random SCHEMAS=1000 bundle exec rspec spec/fuzz/differential_spec.rb
%i[codegen rules].each do |engine|
  RSpec.describe "#{engine.capitalize} engine vs plain engine (differential)" do
    seed = ENV.fetch("SEED", "20261023") == "random" ? Random.new_seed % 1_000_000 : Integer(ENV.fetch("SEED", "20261023"))
    schemas = Integer(ENV.fetch("SCHEMAS", "300"))
    inputs = Integer(ENV.fetch("INPUTS", "40"))

    # The members of an `AnyOf` are validated by the default engine: this one too.
    around do |example|
      default = Model.default_engine
      Model.default_engine = engine
      example.run
    ensure
      Model.default_engine = default
    end

    # Two generators from one seed, one per engine.
    define_method(:sides) { |seed| [engine, :plain].map { |name| Model::RandomSchemas.new(Random.new(seed), engine: name) } }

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
      when Model::Failure then [:failure, errors(gen, value.errors)]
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

    def agree!(seed, what, result, plain)
      return if result == plain

      raise "SEED=#{seed}: #{what}\n#{self.class.top_level_description}: #{result.inspect}\nplain: #{plain.inspect}"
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

    # What {RandomSchemas} never draws (its seeds must keep giving the schemas they always have), put into the
    # schemas it draws: fields that may be missing (Unset), renamed (key:) or of several types (AnyOf), and
    # inputs holding a Failure.
    it "agrees with Unset, key:, AnyOf and Failures added (SEED=#{seed})" do
      a, b = sides(seed + 3)
      choice = Random.new(seed + 3)
      any_of = Model::AnyOf[Integer, String, Model::List[Integer]]
      compared = Hash.new(0)
      schemas.times do
        config, fields = a.schema
        _, fields_b = b.schema
        changes = fields.map { { default: choice.rand < 0.5, key: choice.rand < 0.3, any_of: choice.rand < 0.15 } }
        klasses = [[a, fields], [b, fields_b]].map do |gen, declared|
          gen.model_class(config, declared.zip(changes).map do |(name, type, constraints, options), change|
            type, constraints = any_of, {} if change[:any_of]
            options = { **options.except(:optional, :omittable, :default), **(change[:default] ? { default: Model::Unset } : {}),
                        **(change[:key] ? { key: "#{name}-key" } : {}) }
            [name, type, constraints, options]
          end)
        end
        inputs.times do
          given = [a.input(fields, config[:keys]), b.input(fields_b, config[:keys])]
          edits = changes.map { [choice.rand < 0.3, choice.rand < 0.1, choice.rand(5)] }
          pair = given.zip([[a, fields], [b, fields_b]]).map do |input, (gen, declared)|
            next input unless input.instance_of?(Hash)

            declared.zip(changes, edits).each_with_object(input.dup) do |((name, type, _, _), change, (leave_out, fail, value)), out|
              string = out.keys.first.is_a?(String)
              from = string ? name.to_s : name
              next unless out.key?(from)

              old = out.delete(from)
              next if leave_out

              old = [1, "x", [1], ["x"], nil][value] if change[:any_of]
              old = failure_in(gen, type, old) if fail && !change[:any_of]
              out[string && change[:key] ? "#{name}-key" : from] = old
            end
          end
          results = klasses.zip(pair).map { |klass, input| klass.validate(input) }
          what = "#{config.inspect} #{fields.inspect} #{changes.inspect}\ninput: #{pair[0].inspect}"
          agree!(seed + 3, what, *results.zip([a, b]).map { |result, gen| outcome(gen, result) })
          agree!(seed + 3, "validate_to_h #{what}", *klasses.zip(pair, [a, b]).map do |klass, input, gen|
            dumped = klass.validate_to_h(input)
            dumped.is_a?(Model::Failure) ? errors(gen, dumped.errors) : dumped.inspect # (its containers may be the input's)
          end)
          compared[results[0].failure? ? :invalid : :valid] += 1
          compared[:unset] += 1 if !results[0].failure? && results[0].class.schema[:fields].any? { |f| Model::Unset.equal?(results[0].public_send(f[:name])) }
          compared[:failure] += 1 if pair[0].instance_of?(Hash) && pair[0].values.any? { |value| [*value].any?(Model::Failure) }
        end
      end
      expect(compared.values_at(:valid, :invalid, :unset, :failure)).to all(be > schemas / 10) # none is vacuous
      warn "differential, added features: #{compared}" if ENV["FUZZ_STATS"]
    end

    # The value with a Failure of a nested class in the place of an instance.
    def failure_in(gen, type, value)
      case type
      when Model::RandomSchemas::Spec then gen.spec_class(type).validate(1)
      when Model::RandomSchemas::ListType
        nested = failure_in(gen, type.item, nil)
        nested && value.instance_of?(Array) ? [*value, nested] : value
      when Model::RandomSchemas::MapType
        nested = failure_in(gen, type.value, nil)
        nested && value.instance_of?(Hash) ? { **value, "failed" => nested } : value
      else value
      end
    end
  end
end

# frozen_string_literal: true

require "adornment/model/rspec/random_schemas"
require_relative "../support/validate_to_h_check"

# What an engine generates to read application objects in one pass, against the model's own way
# ({Adornment::Model::Attributes}: read into a Hash, then validate), on random schemas and inputs. Each
# Hash of an input, at every level, becomes a Hash with Symbol keys or an object with readers (some left
# out, some {Unset}), or stays. Hashes are plain ones: in one that compares by identity, text finds a key
# or not by luck. Seeded like spec/fuzz/differential_spec.rb: SEED=<n> or SEED=random, SCHEMAS=, INPUTS=.
%i[codegen rules].each do |engine|
  RSpec.describe "validate_attributes in one pass vs read, then validate on #{engine} (random schemas)" do
    attributes = Adornment::Model::Attributes
    seed = ENV.fetch("SEED", "20261223") == "random" ? Random.new_seed % 1_000_000 : Integer(ENV.fetch("SEED", "20261223"))
    schemas = Integer(ENV.fetch("SCHEMAS", "300"))
    inputs = Integer(ENV.fetch("INPUTS", "40"))

    # An application object with the pairs whose keys are names, at every level.
    def shaped(value, random)
      case value
      when Hash
        pairs = {}.merge(value).to_h { |key, inner| [key, shaped(inner, random)] }
        names = pairs.select { |key, _| (String === key || Symbol === key) && key.to_s.ascii_only? && /\A[a-z]\w*\z/.match?(key) }
        case random.rand(4)
        when 0 then pairs
        when 1 then names.transform_keys(&:to_sym)
        else object(names.transform_keys(&:to_sym), random)
        end
      when Array then value.instance_of?(Array) ? value.map { |item| shaped(item, random) } : value
      else value
      end
    end

    # @return [Object] with a reader per name, but those left out
    def object(values, random)
      given = values.reject { random.rand(12).zero? }
      given = given.transform_values { |value| random.rand(12).zero? ? Adornment::Model::Unset : value }
      Class.new { given.each { |name, value| define_method(name) { value } } }.new
    end

    it "returns the same result for every input (SEED=#{seed})" do
      gen = Model::RandomSchemas.new(Random.new(seed), engine: engine)
      random = Random.new(seed)
      compared = Hash.new(0)
      schemas.times do
        config, fields = gen.schema
        klass = gen.model_class(config, fields)
        inputs.times do
          given = gen.input(fields, :string)
          input = shaped(given, random)
          next if klass === input

          expected = attributes.validate(klass, :__model_validate_str, input)
          actual = klass.validate_attributes(input)
          problem = ("validate_attributes: #{expected.inspect} vs #{actual.inspect}" unless expected.failure? ? expected == actual : same?(expected, actual))
          problem ||= ValidateToHCheck.compare(klass, expected, klass.validate_attributes_to_h(input))
          raise "SEED=#{seed}: #{config.inspect} #{fields.inspect}\ninput: #{input.inspect} (from #{given.inspect})\n#{problem}" if problem

          compared[expected.failure? ? :invalid : :valid] += 1
        end
      end
      expect(compared.values_at(:valid, :invalid)).to all(be > schemas) # neither side is vacuous
      warn "validate_attributes differential: #{compared}" if ENV["FUZZ_STATS"]
    end

    def same?(expected, actual)
      actual.instance_of?(expected.class) && ValidateToHCheck.compare(expected.class, expected, expected.class.__model_dump(actual)).nil?
    end
  end
end

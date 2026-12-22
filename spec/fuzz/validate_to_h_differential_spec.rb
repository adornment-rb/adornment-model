# frozen_string_literal: true

require "adornment/model/rspec/random_schemas"
require_relative "../support/validate_to_h_check"

# An engine's own `validate_to_h` against `validate` + `to_h`, on random schemas and inputs (the
# generator of spec/fuzz/differential_spec.rb): valid input must give the same Hash, compared
# strictly, invalid input the same Failure ({ValidateToHCheck.compare}). Seeded like that spec:
# SEED=<n> or SEED=random, SCHEMAS=, INPUTS=.
%i[codegen rules].each do |engine|
  RSpec.describe "validate_to_h vs validate + to_h on #{engine} (random schemas)" do
    seed = ENV.fetch("SEED", "20261025") == "random" ? Random.new_seed % 1_000_000 : Integer(ENV.fetch("SEED", "20261025"))
    schemas = Integer(ENV.fetch("SCHEMAS", "300"))
    inputs = Integer(ENV.fetch("INPUTS", "40"))

    it "returns the same result for every input (SEED=#{seed})" do
      gen = Model::RandomSchemas.new(Random.new(seed), engine: engine)
      compared = Hash.new(0)
      schemas.times do
        config, fields = gen.schema
        klass = gen.model_class(config, fields)
        inputs.times do
          input = gen.input(fields, config[:keys])
          result = klass.validate(input)
          problem = ValidateToHCheck.compare(klass, result, klass.validate_to_h(input))
          raise "SEED=#{seed}: #{config.inspect} #{fields.inspect}\ninput: #{input.inspect}\n#{problem}" if problem

          compared[result.failure? ? :invalid : :valid] += 1
        end
      end
      expect(compared.values_at(:valid, :invalid)).to all(be > schemas) # neither side is vacuous
      warn "validate_to_h differential: #{compared}" if ENV["FUZZ_STATS"]
    end
  end
end

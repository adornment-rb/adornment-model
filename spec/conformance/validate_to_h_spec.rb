# frozen_string_literal: true

require_relative "../support/validate_to_h_check"

# The conformance suite on each engine, every validate call checked against validate_to_h: see
# {ValidateToHCheck} (spec/support/validate_to_h_check.rb).
RSpec.describe "validate_to_h against validate + to_h (differential, conformance inputs)" do
  %i[codegen plain rules].each do |engine|
    context "on #{engine}" do
      before { ValidateToHCheck.record }
      after { ValidateToHCheck.check_all }

      it_behaves_like "an adornment-model engine", engine
    end
  end

  after(:context) do
    counts = ValidateToHCheck.counts
    warn "validate_to_h differential: #{counts}" if ENV["FUZZ_STATS"]
    # Not vacuous (the numbers depend on which examples ran: a filtered run checks fewer).
    raise "validate_to_h differential compared nothing: #{counts}" if counts.values.sum.zero?
  end
end

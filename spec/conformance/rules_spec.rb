# frozen_string_literal: true

# The conformance suite (lib/adornment/model/rspec/conformance) on the rules engine.
RSpec.describe "Rules engine" do
  it_behaves_like "an adornment-model engine", :rules
end

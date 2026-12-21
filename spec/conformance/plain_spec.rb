# frozen_string_literal: true

# The conformance suite (lib/adornment/model/rspec/conformance) on the reference engine.
RSpec.describe "Plain engine" do
  it_behaves_like "an adornment-model engine", :plain
end

# frozen_string_literal: true

# The conformance suite (lib/adornment/model/rspec/conformance) on the default engine.
RSpec.describe "Codegen engine" do
  it_behaves_like "an adornment-model engine", :codegen
end

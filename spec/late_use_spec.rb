# frozen_string_literal: true

require "open3"
require "rbconfig"

# An application validates one class for a while, then another, or gives a class its first list with an item in it.
# YJIT has compiled the code around by then, and the new class or branch must not stay slower for that: it did, up
# to three times ({Adornment::Model::Engines::Codegen::Emitter} says why). support/late_use.rb has the cases.
RSpec.describe "Speed with YJIT, whatever a class was used for before" do
  yjit = system(RbConfig.ruby, "--yjit", "-e", "exit RubyVM::YJIT.enabled?", err: File::NULL)

  %w[codegen rules].each do |engine|
    it "is the same on the #{engine} engine", skip: (yjit ? false : "this Ruby has no YJIT") do
      script = File.join(__dir__, "support/late_use.rb")
      # A case is slow every time, a busy machine is not.
      runs = Enumerator.produce { Open3.capture2e(RbConfig.ruby, "--yjit", "-I", LIB, script, engine) }.lazy
      slow, status = runs.take(3).find { |out, _| out.empty? } || runs.first
      expect(status).to be_success, slow
      expect(slow).to eq("")
    end
  end
end

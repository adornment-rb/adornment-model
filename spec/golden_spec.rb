# frozen_string_literal: true

require "zlib"

# The generated source of every class the specs compile (in a fixed, deterministic run: see
# spec/support/golden.rb) and of the benchmark profiles' classes is byte-identical to the
# recorded golden file. Classes are matched by the example that compiled them and their order in
# it, so adding a spec file (which reorders the seeded run) changes nothing but adds classes.
# `rake golden` re-records the file: when a change to the generated code is meant, or a spec
# that compiles new classes is added.
RSpec.describe "Model generated source (golden)" do
  # One recording run for both files.
  recording = nil
  run = -> { recording ||= Golden.run }

  { "spec/golden/generated_sources.txt.gz" => [Golden::FILE, 0],
    "spec/golden/rules_sources.txt.gz (the rules engine)" => [Golden::RULES_FILE, 2] }.each do |title, (file, index)|
    it "is byte-identical to #{title}" do
      expected = Golden.parse(Zlib.gunzip(File.binread(file))).to_h
      recorded = Golden.parse(run.call[index])
      actual = recorded.to_h
      expect(actual.size).to eq(recorded.size) # every key is unique
      missing = expected.keys - actual.keys
      added = actual.keys - expected.keys
      differing = (expected.keys & actual.keys).reject { |key| expected[key] == actual[key] }
      detail = differing.first(3).map do |key|
        now = actual[key].lines
        was = expected[key].lines
        line = now.zip(was).index { |a, b| a != b } || [now.size, was.size].min
        "#{key}, line #{line + 1}:\n  golden: #{was[line].inspect}\n  now:    #{now[line].inspect}"
      end
      expect(differing).to be_empty, "#{differing.size} of #{expected.size} classes differ:\n#{detail.join("\n")}"
      expect(missing).to be_empty, "classes in the golden file no longer compiled (rake golden if intended):\n#{missing.first(5).join("\n")}"
      expect(added).to be_empty, "classes not in the golden file yet (rake golden to record them):\n#{added.first(5).join("\n")}"
      expect(actual.size).to be > 500
    end
  end
end

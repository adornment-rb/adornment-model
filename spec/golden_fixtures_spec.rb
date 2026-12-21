# frozen_string_literal: true

require_relative "support/golden_fixtures"

# The generated source of every fixture schema in spec/support/golden_fixtures.rb, under every
# mode x extra x keys combination, byte for byte as in test/golden/<fixture>_<mode>_<extra>_<keys>.rb.
# UPDATE_GOLDEN=1 rewrites the files (only for an intended change to the generated code).
RSpec.describe "Model generated source per fixture (test/golden)" do
  dir = File.expand_path("../test/golden", __dir__)

  it "is byte-identical to test/golden/*.rb" do
    rendered = GoldenFixtures.render_all
    expect(rendered.size).to eq(GoldenFixtures::FIXTURES.size * GoldenFixtures::CONFIGS.size)
    if ENV["UPDATE_GOLDEN"] == "1"
      Dir[File.join(dir, "*.rb")].each { |path| File.delete(path) }
      rendered.each { |file, text| File.binwrite(File.join(dir, file), text) }
    end
    stale = Dir[File.join(dir, "*.rb")].map { |path| File.basename(path) } - rendered.keys
    expect(stale).to be_empty, "golden files no fixture renders: #{stale.join(', ')}"
    rendered.each do |file, text|
      path = File.join(dir, file)
      expect(File.exist?(path)).to be(true), "#{file} missing (UPDATE_GOLDEN=1 to record)"
      golden = File.binread(path)
      next if golden == text.b

      line = text.b.lines.zip(golden.lines).index { |a, b| a != b }
      raise "#{file} differs at line #{line.to_i + 1}:\n  golden: #{golden.lines[line.to_i].inspect}\n  now:    #{text.b.lines[line.to_i].inspect}"
    end
  end
end

# Table slots are numbered by key, not by the order the compiler builds its views: rendering again
# with the views built in shuffled orders (parts, validators, fields, a field's pieces) gives the
# same source, byte for byte, for every fixture class.
RSpec.describe "Model generated source, view-building order" do
  it "does not depend on the order the views are built in" do
    classes = GoldenFixtures::FIXTURES.values.flat_map { |build| GoldenFixtures::CONFIGS.flat_map { |config| build.call(config) } }
    classes.each(&:__model_compile!)
    shuffled = 0
    classes.each do |klass|
      5.times do |seed|
        expect(Model::Engines::Codegen::Compiler.source(klass, build_order: Random.new(seed))).to eq(klass.__model_source)
        shuffled += 1
      end
    end
    expect(shuffled).to eq(classes.size * 5)
  end
end

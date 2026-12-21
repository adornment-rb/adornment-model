# frozen_string_literal: true

require "open3"
require "rbconfig"

# The templates compile on the first class compile, once, also when many threads ask for the
# renderer at the same moment (class compiles are serialized by the gem's compile lock; the
# renderer's own lock covers any other caller). Run in a fresh process: in this one the
# templates are already compiled.
RSpec.describe "Model template compilation" do
  it "happens on first use, once, under concurrent first calls" do
    script = <<~'RUBY'
      require "adornment/model"
      erb_at_require = defined?(ERB) ? "loaded" : "not loaded"
      compiles = 0
      Adornment::Model::Engines::Codegen::Renderer.singleton_class.prepend(Module.new { define_method(:compile_templates) { compiles += 1; sleep 0.01; super() } })
      classes = Array.new(16) { Class.new { include Adornment::Model[]; Field(Integer); attr_reader :a; Field(Adornment::Model::List[String]); attr_reader :b } }
      gate = Queue.new
      threads = classes.map do |klass|
        Thread.new { gate.pop; [Adornment::Model::Engines::Codegen::Renderer.instance.object_id, klass.__model_compile!.__model_source] }
      end
      classes.size.times { gate << true }
      results = threads.map(&:value)
      puts erb_at_require, compiles, results.map(&:first).uniq.size, results.map(&:last).uniq.size
    RUBY
    out, status = Open3.capture2e(RbConfig.ruby, "-I", File.expand_path("../../lib", __dir__), "-e", script)
    expect(status).to be_success, out
    expect(out.lines.map(&:chomp)).to eq(["not loaded", "1", "1", "1"])
  end
end

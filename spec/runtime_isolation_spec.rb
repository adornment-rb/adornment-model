# frozen_string_literal: true

require "open3"
require "rbconfig"
require "tmpdir"

# The shipped conformance suite (lib/adornment/model/rspec/) is for engine authors' specs only:
# rspec is no runtime dependency, and the gem loads and works in a process that cannot load it.
RSpec.describe "Runtime isolation of the conformance suite" do
  gem_dir = File.expand_path("..", __dir__)

  it "has no rspec among the runtime dependencies" do
    spec = Gem::Specification.load(File.join(gem_dir, "adornment-model.gemspec"))
    expect(spec.runtime_dependencies.map(&:name)).to contain_exactly("adornment-core", "json", "erb")
  end

  it "loads and validates in a bundle without rspec, and never loads rspec" do
    probe = <<~'RUBY'
      begin
        require "rspec/core"
        abort "rspec is loadable in this bundle"
      rescue LoadError
        nil
      end
      require "adornment/model"
      klass = Class.new { include Adornment::Model[engine: :plain]; Field(Integer, gt: 0); attr_reader :id }
      other = Class.new { include Adornment::Model[]; Field(Integer, gt: 0); attr_reader :id }
      abort "plain: #{klass.validate("id" => "1").inspect}" unless klass.validate("id" => "1").id == 1
      abort "codegen: #{other.validate("id" => 0).inspect}" unless other.validate("id" => 0).failure?
      loaded = $LOADED_FEATURES.grep(%r{/rspec|adornment/model/rspec/})
      abort "loaded: #{loaded.first(3)}" unless loaded.empty?
      puts "ok"
    RUBY
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "Gemfile"), "source \"https://rubygems.org\"\ngemspec path: #{gem_dir.inspect}\n")
      FileUtils.cp(File.join(gem_dir, "Gemfile.lock"), File.join(dir, "Gemfile.lock"))
      env = { "BUNDLE_GEMFILE" => File.join(dir, "Gemfile"), "RUBYOPT" => nil, "RUBYLIB" => nil }
      # Where this bundle installed its gems (CI: vendor/bundle, set in this project's
      # .bundle/config, which the other bundle does not read); unset, the system gems.
      path = Bundler.settings[:path]
      env["BUNDLE_PATH"] = File.expand_path(path, gem_dir) if path
      out, status = Bundler.with_unbundled_env do
        Open3.capture2e(env, RbConfig.ruby, "-rbundler/setup", "-e", probe, chdir: dir)
      end
      expect([out.strip, status.success?]).to eq(["ok", true])
    end
  end
end

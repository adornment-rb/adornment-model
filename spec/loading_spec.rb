# frozen_string_literal: true

require "open3"
require "rbconfig"

# The gem loads without RubyGems (`ruby --disable-gems`), with adornment-core and json on the
# load path: nothing at load time may reach for Gem.
RSpec.describe "loading" do
  it "loads and validates without RubyGems" do
    core = File.join(Gem.loaded_specs.fetch("adornment-core").full_gem_path, "lib")
    json = Gem.loaded_specs["json"]&.then { |spec| File.join(spec.full_gem_path, "lib") } # the default json needs no path
    paths = [LIB, core, json].compact
    code = 'require "adornment/model"; puts Adornment::Model::TypeAdapter[Integer].validate("7"); puts defined?(Gem).inspect'
    out, status = Open3.capture2e({ "RUBYOPT" => nil, "BUNDLE_GEMFILE" => nil }, RbConfig.ruby, "--disable-gems",
                                  *paths.flat_map { |path| ["-I", path] }, "-e", code)
    expect(status).to be_success, out
    expect(out.lines.map(&:strip)).to eq(%w[7 nil])
  end
end

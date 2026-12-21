# frozen_string_literal: true

source "https://rubygems.org"

gemspec

# CI's json axis (.github/workflows/ci.yml): JSON_GEM=oldest pins the oldest supported json
# (the one that ships with this Ruby when it is 2.13 or later, as Ruby 4.0's is; 2.13.x on Ruby
# 3.3 and 3.4), JSON_GEM=latest the newest 3.x; unset, Bundler picks.
case ENV["JSON_GEM"]
when "oldest"
  bundled = Gem::Specification.default_stubs("json*.gemspec").first.version
  gem "json", bundled >= Gem::Version.new("2.13") ? "= #{bundled}" : "~> 2.13.0"
when "latest" then gem "json", "~> 3.0"
end

gem "rake"
gem "rspec", "~> 3.13"

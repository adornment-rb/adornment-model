# frozen_string_literal: true

require_relative "lib/adornment/model/version"

Gem::Specification.new do |spec|
  spec.name = "adornment-model"
  spec.version = Adornment::Model::VERSION
  spec.authors = ["Yaroslav Zahoruiko"]
  spec.email = ["zahoruiko.yaroslav@gmail.com"]

  spec.summary = "Fast validating DTOs declared with adornment-core annotations."
  spec.description = <<~DESC
    Data transfer objects as plain Ruby classes: `Field` annotations above attribute readers,
    `Validates` above custom validator methods. Each class's schema is compiled once into
    specialized Ruby methods (validation, coercion, construction, serialization), so validating
    input runs one generated method with inlined checks. validate never raises for any input
    value; validate_json parses and validates JSON. Depends on adornment-core and json.
  DESC
  spec.homepage = "https://github.com/adornment-rb/adornment-model"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.metadata["homepage_uri"] = spec.homepage
  spec.metadata["changelog_uri"] = "#{spec.homepage}/blob/main/CHANGELOG.md"
  spec.metadata["bug_tracker_uri"] = "#{spec.homepage}/issues"
  spec.metadata["rubygems_mfa_required"] = "true"

  spec.files = Dir["lib/**/*.rb", "lib/adornment/model/engines/codegen/templates/*.rb.erb", "README.md", "CHANGELOG.md", "BENCHMARKS.md", "LICENSE"]
  spec.require_paths = ["lib"]

  spec.add_dependency "adornment-core", "~> 0.1"
  # validate_json. 2.13 is the oldest that can reject duplicate keys (`allow_duplicate_key:`), so
  # they are invalid_json on every supported json; Ruby 3.3 and 3.4 ship 2.7 and 2.9, so Bundler
  # installs a newer one there. Lone surrogate escapes are the json gem's: see README, "JSON".
  spec.add_dependency "json", ">= 2.13"
  # The code generator's templates. A default gem (4.0 ships with Ruby 3.3); the explicit
  # dependency keeps it installable if it leaves the default set.
  spec.add_dependency "erb", ">= 4.0"
end

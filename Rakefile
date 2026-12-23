# frozen_string_literal: true

require "rspec/core/rake_task"

RSpec::Core::RakeTask.new(:spec)

# Re-records spec/golden/generated_sources.txt.gz and rules_sources.txt.gz (see spec/support/golden.rb): only
# when a change to the generated source is intended, and listed in its commit.
desc "Record the golden generated source"
task :golden do
  require "zlib"
  require "rspec/core"
  require_relative "spec/support/golden"
  text, _output, rules = Golden.run
  { Golden::FILE => text, Golden::RULES_FILE => rules }.each do |file, recorded|
    Zlib::GzipWriter.open(file, Zlib::BEST_COMPRESSION) { |gz| gz.mtime = 0; gz.write(recorded) }
    puts "#{file}: #{Golden.parse(recorded).size} classes"
  end
end

# The differential fuzz on a new random seed (CI runs the fixed one). The seed is printed; a
# failure is reproduced with SEED=<n> bundle exec rspec spec/fuzz/differential_spec.rb.
# SCHEMAS= and INPUTS= scale the run (default here: 1000 x 40).
namespace :fuzz do
  desc "Run the differential fuzz (codegen and rules against plain) on a random seed"
  task :random do
    seed = Random.new_seed % 1_000_000
    puts "SEED=#{seed}"
    env = { "SEED" => seed.to_s, "SCHEMAS" => ENV.fetch("SCHEMAS", "1000"), "INPUTS" => ENV.fetch("INPUTS", "40") }
    sh(env, "bundle", "exec", "rspec", "spec/fuzz/differential_spec.rb")
  end
end

task default: :spec

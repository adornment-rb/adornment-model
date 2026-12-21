# frozen_string_literal: true

# Runs suite.rb for every implementation, without and with YJIT, ROUNDS times (default 3), and
# writes results/<ruby version>.{json,md}: the mean of the rounds ± error (see Harness.aggregate).
# Usage: ruby run.rb   (env: ROUNDS=3 TIME=2 WARMUP=1; RENDER=1 re-renders the .md from the .json)
require_relative "harness"

IMPLS = ENV.fetch("IMPLS", "codegen model_plain dry plain robust").split.freeze
LABELS = { "codegen" => "adornment-model (codegen)", "model_plain" => "adornment-model (plain engine)", "dry" => "dry-schema + dry-struct",
           "plain" => "plain Ruby", "robust" => "plain Ruby, robust" }.freeze
ROUNDS = Integer(ENV.fetch("ROUNDS", "3"))

version = "#{RUBY_VERSION}-#{RUBY_PLATFORM}"
results = File.join(__dir__, "results")
Dir.mkdir(results) unless Dir.exist?(results)
json = File.join(results, "#{version}.json")
if ENV["RENDER"] == "1"
  rows = JSON.parse(File.read(json))
else
  rows = Harness.measure(IMPLS, rounds: ROUNDS)
  File.write(json, JSON.pretty_generate(rows))
end
stats = Harness.aggregate(rows)

md = +"Ruby #{RUBY_VERSION} (#{RUBY_PLATFORM}), #{Time.now.utc.strftime('%Y-%m-%d')}, #{ROUNDS} rounds. " \
     "Mean iterations per second ± error / objects allocated per call.\n"
Harness::JITS.each_key do |jit|
  md << "\n### #{jit}\n\n| case | #{IMPLS.map { |i| LABELS[i] }.join(' | ')} | codegen vs dry | codegen vs plain | codegen vs robust |\n"
  md << "|---|#{'---|' * (IMPLS.size + 3)}\n"
  stats.keys.select { |j, _, _| j == jit }.map { |_, c, _| c }.uniq.each do |name|
    by = IMPLS.to_h { |i| [i, stats.fetch([jit, name, i])] }
    cells = IMPLS.map { |i| "#{Harness.fmt_ips(by[i]['ips'])} ±#{by[i]['error'].round}% / #{by[i]['allocs'].round(1)}" }
    ratio = ->(other) { format("%.1fx", by["codegen"]["ips"] / by[other]["ips"]) }
    md << "| #{name} | #{cells.join(' | ')} | #{ratio.call('dry')} | #{ratio.call('plain')} | #{ratio.call('robust')} |\n"
  end
end
File.write(File.join(results, "#{version}.md"), md)
puts md

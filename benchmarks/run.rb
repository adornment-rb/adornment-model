# frozen_string_literal: true

# Runs suite.rb for every implementation, without and with YJIT, ROUNDS times (default 3), and
# writes results/<ruby version>.{json,md}: the mean of the rounds ± error (see Harness.aggregate).
# Usage: ruby run.rb   (env: ROUNDS=3 TIME=2 WARMUP=1; RENDER=1 re-renders the .md from the .json; REUSE=1
# measures this gem only, and takes dry and plain Ruby from the last results: see Harness.reused; IMPLS= the
# implementations, for example with model_plain, the plain engine)
require_relative "harness"

IMPLS = ENV.fetch("IMPLS", "codegen model_rules dry plain").split.freeze
LABELS = { "codegen" => "adornment-model (codegen)", "model_rules" => "adornment-model (rules engine)", "model_plain" => "adornment-model (plain engine)", "dry" => "dry-schema + dry-struct",
           "plain" => "plain Ruby" }.freeze
# The ratios shown: [an implementation, the one it is compared with, a format].
RATIOS = [%w[codegen dry %.1fx], %w[codegen plain %.2fx], %w[model_rules dry %.1fx], %w[model_rules plain %.2fx], %w[model_rules codegen %.2fx]].freeze
SHORT = { "codegen" => "codegen", "model_rules" => "rules", "dry" => "dry", "plain" => "plain Ruby" }.freeze
ROUNDS = Integer(ENV.fetch("ROUNDS", "3"))

json = Harness::RESULTS
Dir.mkdir(File.dirname(json)) unless Dir.exist?(File.dirname(json))
if ENV["RENDER"] == "1"
  rows = JSON.parse(File.read(json))
else
  rows = Harness.measure(IMPLS, rounds: ROUNDS)
  File.write(json, JSON.pretty_generate(rows))
end
stats = Harness.aggregate(rows)

md = +"Ruby #{RUBY_VERSION} (#{RUBY_PLATFORM}), #{Time.now.utc.strftime('%Y-%m-%d')}, #{ROUNDS} rounds. " \
     "Mean iterations per second ± error / objects allocated per call.\n"
measured = rows.filter_map { |r| "#{r['impl']} #{r['date']}" if r["date"] }.uniq
md << "Baselines measured: #{measured.join(', ')}.\n" if measured.any?
Harness::JITS.each_key do |jit|
  md << "\n### #{jit}\n\n| case | #{[*IMPLS.map { |i| LABELS[i] }, *RATIOS.map { |a, b, _| "#{SHORT[a]} vs #{SHORT[b]}" }].join(' | ')} |\n"
  md << "|---|#{'---|' * (IMPLS.size + RATIOS.size)}\n"
  stats.keys.select { |j, _, _| j == jit }.map { |_, c, _| c }.uniq.each do |name|
    by = IMPLS.to_h { |i| [i, stats.fetch([jit, name, i])] }
    cells = IMPLS.map { |i| "#{Harness.fmt_ips(by[i]['ips'])} ±#{by[i]['error'].round}% / #{by[i]['allocs'].round(1)}" }
    ratios = RATIOS.map { |a, b, digits| format(digits, by[a]["ips"] / by[b]["ips"]) }
    md << "| #{name} | #{[*cells, *ratios].join(' | ')} |\n"
  end
end
File.write(json.sub(/json\z/, "md"), md)
puts md

# frozen_string_literal: true

# validate_json vs JSON.parse + validate, without and with YJIT, ROUNDS rounds (default 3):
# writes results/json-<ruby version>.md. Usage: ruby json.rb   (env: ROUNDS=3 TIME=2 WARMUP=1)
require_relative "harness"

ROUNDS = Integer(ENV.fetch("ROUNDS", "3"))
WAYS = ["parse+validate", "parse(freeze)+validate", "validate_json"].freeze
SUITE = File.join(__dir__, "json_suite.rb")
# A process for each case: under YJIT, what ran before can change the speed of what is measured next.
CASES = IO.popen({ "BUNDLE_GEMFILE" => Harness::GEMFILE, "ONLY" => "list" }, [RbConfig.ruby, SUITE], &:readlines).map(&:chomp)

rows = []
ROUNDS.times do |round|
  Harness::JITS.to_a.product(CASES).each do |(jit, flags), only|
    out = IO.popen({ "BUNDLE_GEMFILE" => Harness::GEMFILE, "ONLY" => only }, [RbConfig.ruby, *flags, SUITE], &:read)
    abort "json_suite.rb failed (#{only}, #{jit}, round #{round + 1})" unless $?.success?
    Harness.progress(out, jit, round)
    out.each_line { |line| rows << JSON.parse(line).merge("jit" => jit, "round" => round + 1) }
  end
end
stats = Harness.aggregate(rows)

md = +"Ruby #{RUBY_VERSION} (#{RUBY_PLATFORM}), #{Time.now.utc.strftime('%Y-%m-%d')}, #{ROUNDS} rounds. " \
     "Mean iterations per second ± error / objects allocated per call.\n"
Harness::JITS.each_key do |jit|
  md << "\n### #{jit}\n\n| case | #{WAYS.join(' | ')} | validate_json vs parse+validate |\n|---|#{'---|' * (WAYS.size + 1)}\n"
  stats.keys.select { |j, _, _| j == jit }.map { |_, c, _| c }.uniq.each do |name|
    by = WAYS.to_h { |w| [w, stats.fetch([jit, name, w])] }
    cells = WAYS.map { |w| "#{Harness.fmt_ips(by[w]['ips'])} ±#{by[w]['error'].round}% / #{by[w]['allocs'].round(1)}" }
    md << "| #{name} | #{cells.join(' | ')} | #{format('%.2fx', by['validate_json']['ips'] / by['parse+validate']['ips'])} |\n"
  end
end
results = File.join(__dir__, "results")
File.write(File.join(results, "json-#{RUBY_VERSION}-#{RUBY_PLATFORM}.md"), md)
puts md

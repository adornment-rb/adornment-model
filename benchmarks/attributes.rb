# frozen_string_literal: true

# validate_attributes against a Hash copied by hand, per engine, without and with YJIT, ROUNDS rounds
# (default 3): writes results/attributes-<ruby version>.md.
# Usage: ruby attributes.rb   (env: ROUNDS=3 TIME=2 WARMUP=1)
require_relative "harness"

ROUNDS = Integer(ENV.fetch("ROUNDS", "3"))
WAYS = ["copy + validate_to_h", "validate_attributes_to_h", "validate_attributes"].freeze
SUITE = File.join(__dir__, "attributes_suite.rb")

rows = []
ROUNDS.times do |round|
  Harness::JITS.each do |jit, flags|
    %w[codegen rules].each do |engine|
      out = IO.popen({ "BUNDLE_GEMFILE" => Harness::GEMFILE, "ENGINE" => engine }, [RbConfig.ruby, *flags, SUITE], &:read)
      abort "attributes_suite.rb failed (#{engine}, #{jit}, round #{round + 1})" unless $?.success?
      Harness.progress(out, jit, round)
      out.each_line { |line| rows << JSON.parse(line).merge("jit" => jit, "round" => round + 1) }
    end
  end
end
stats = Harness.aggregate(rows)

md = +"Ruby #{RUBY_VERSION} (#{RUBY_PLATFORM}), #{Time.now.utc.strftime('%Y-%m-%d')}, #{ROUNDS} rounds. An order with 20 lines. " \
     "Mean microseconds per call ± error / objects allocated per call. A String Hash needs no copy.\n"
Harness::JITS.each_key do |jit|
  md << "\n### #{jit}\n\n| source, engine | #{WAYS.join(' | ')} |\n|---|#{'---|' * WAYS.size}\n"
  stats.keys.select { |j, _, _| j == jit }.map { |_, c, _| c }.uniq.group_by { |c| c.split(", ").first }.values.flatten.each do |name|
    cells = WAYS.map { |way| stats.fetch([jit, name, way]).then { |s| "#{format('%.1f', 1e6 / s['ips'])} ±#{s['error'].round}% / #{s['allocs'].round}" } }
    md << "| #{name} | #{cells.join(' | ')} |\n"
  end
end
File.write(File.join(__dir__, "results", "attributes-#{RUBY_VERSION}-#{RUBY_PLATFORM}.md"), md)
puts md

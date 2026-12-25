# frozen_string_literal: true

# The speed gate of the rules engine: on every case, under the interpreter and YJIT, `engine: :rules` must reach
# a share of the speed of the default engine (codegen). Exits 1 otherwise.
#
# There are three limits, for the two engines differ in what reaches a rule. A value that is valid as it is given
# mostly does not: the generated method tells so itself, and both engines take the same time. A value that has to
# be converted or refused costs the rules engine the call of its rule, where codegen has the same lines printed
# into its method. So does every item of some lists, valid or not (profiles/lists.rb).
#
#   MIN_VALID  (0.85)                        input that is valid as it is given
#   MIN_OTHER  (0.7 YJIT, 0.65 interpreter)  input that is converted (text) or refused
#   ITEMS      (0.65 YJIT, 0.5 interpreter)  the lists of Profiles::Lists::SLOWER: what they reach today
#
# Every case runs in a process of its own: with YJIT, a case measured after others in one process can be
# slower than alone. Means of ROUNDS rounds.
# Usage: ruby check_rules.rb   (env: MIN_VALID MIN_OTHER_YJIT MIN_OTHER_INTERPRETER ROUNDS=2 TIME=1 WARMUP=0.5)
require_relative "harness"
require_relative "profiles/lists"

LIMITS = { valid: Float(ENV.fetch("MIN_VALID", "0.85")),
           "YJIT" => Float(ENV.fetch("MIN_OTHER_YJIT", "0.7")),
           "interpreter" => Float(ENV.fetch("MIN_OTHER_INTERPRETER", "0.65")) }.freeze
ITEMS = { "YJIT" => 0.65, "interpreter" => 0.5 }.freeze
ROUNDS = Integer(ENV.fetch("ROUNDS", "2"))
ENGINES = %w[codegen model_rules].freeze
SETTINGS = { "TIME" => ENV.fetch("TIME", "1"), "WARMUP" => ENV.fetch("WARMUP", "0.5"), "SHAPES" => "1", "BUNDLE_GEMFILE" => Harness::GEMFILE }.freeze

def suite(env, flags = [])
  out = IO.popen(SETTINGS.merge(env), [RbConfig.ruby, *flags, Harness::SUITE], &:read)
  abort "suite.rb failed for #{env}" unless $?.success?
  out.lines.map { |line| JSON.parse(line) }
end

cases = suite("IMPL" => "codegen", "CASES" => "list")
# Valid, but not as given: its text is converted.
as_given = ->(row) { row["valid"] && !row["case"].include?("(text)") }
limit_of = lambda do |row, jit|
  next ITEMS.fetch(jit) if Profiles::Lists::SLOWER.include?(row["case"])

  as_given.call(row) ? LIMITS.fetch(:valid) : LIMITS.fetch(jit)
end

rows = []
ROUNDS.times do |round|
  Harness::JITS.each do |jit, flags|
    cases.each do |row|
      ENGINES.each do |impl|
        measured = suite({ "IMPL" => impl, "CASE" => row["case"] }, flags).first.merge("jit" => jit, "round" => round + 1)
        warn format("round %d  %-11s  %-12s  %-46s %9s/s", round + 1, jit, impl, row["case"], Harness.fmt_ips(measured["ips"]))
        rows << measured
      end
    end
  end
end

stats = Harness.aggregate(rows)
failures = 0
puts format("%-12s %-46s %12s %12s %14s", "jit", "case", "codegen", "rules", "rules/codegen")
Harness::JITS.each_key do |jit|
  cases.each do |row|
    codegen, rules = ENGINES.map { |impl| stats.fetch([jit, row["case"], impl]) }
    ratio = rules["ips"] / codegen["ips"]
    limit = limit_of.call(row, jit)
    failures += 1 if ratio < limit
    cell = ->(s) { "#{Harness.fmt_ips(s['ips'])}±#{s['error'].round}%" }
    puts format("%-12s %-46s %12s %12s %14.2f%s", jit, row["case"], cell.call(codegen), cell.call(rules), ratio, ratio < limit ? "  < #{limit}" : "")
  end
end
puts failures.zero? ? "OK: rules/codegen is within its limits on every case" : "FAIL: #{failures} case(s) below their limit"
exit(failures.zero? ? 0 : 1)

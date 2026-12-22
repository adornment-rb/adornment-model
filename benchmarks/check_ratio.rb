# frozen_string_literal: true

# The speed gate, run after every phase: on every valid-input case, under the interpreter and
# YJIT, adornment-model must reach MIN_RATIO (default 0.7) of the robust hand-written validator's
# iterations per second (profiles/robust.rb: plain Ruby that keeps adornment-model's invariant; means of ROUNDS
# rounds, default 3). Exits 1 otherwise. adornment-model vs the naive hand-written validator (IMPL=plain, none
# of the robustness checks) is shown for information only.
# Usage: ruby check_ratio.rb   (env: MIN_RATIO=0.7 ROUNDS=3 TIME=2 WARMUP=1; REUSE=1 takes the naive one from
# run.rb's last results: see Harness.reused)
require_relative "harness"

MIN_RATIO = Float(ENV.fetch("MIN_RATIO", "0.7"))
ROUNDS = Integer(ENV.fetch("ROUNDS", "3"))

stats = Harness.aggregate(Harness.measure(%w[codegen robust plain], rounds: ROUNDS, env: { "ONLY" => "valid" }))
failures = 0
puts format("%-12s %-40s %10s %10s %10s %9s %8s", "jit", "case", "codegen", "robust", "plain", "codegen/robust", "codegen/plain")
stats.keys.filter_map { |jit, name, impl| [jit, name] if impl == "codegen" }.each do |jit, name|
  codegen, robust, plain = %w[codegen robust plain].map { |impl| stats.fetch([jit, name, impl]) }
  ratio = codegen["ips"] / robust["ips"]
  ok = ratio >= MIN_RATIO
  failures += 1 unless ok
  cell = ->(s) { "#{Harness.fmt_ips(s['ips'])}±#{s['error'].round}%" }
  puts format("%-12s %-40s %10s %10s %10s %9.2f %8.2f%s", jit, name, cell.call(codegen), cell.call(robust), cell.call(plain),
              ratio, codegen["ips"] / plain["ips"], ok ? "" : "  < #{MIN_RATIO}")
end
puts failures.zero? ? "OK: codegen/robust >= #{MIN_RATIO} on every valid case" : "FAIL: #{failures} case(s) below #{MIN_RATIO}"
exit(failures.zero? ? 0 : 1)

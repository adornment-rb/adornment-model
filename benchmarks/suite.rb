# frozen_string_literal: true

# One implementation per process: IMPL=codegen|model_rules|model_plain|dry|plain|robust ruby [--yjit] suite.rb
# (codegen: adornment-model with its default engine; model_rules, model_plain: with engine: :rules, :plain).
# Prints one JSON line per case: iterations per second (benchmark-ips), its error, and objects
# allocated per call (GC.stat delta over CALLS calls after warmup). ONLY=valid runs only the
# cases whose input is valid; CASE=<name> runs that case alone (check_rules.rb: a case measured after others
# can be slower with YJIT); CASES=list prints the names and whether their input is valid. SHAPES=1 adds
# profiles/lists.rb, which only this gem has.
# Run through run.rb, check_ratio.rb or check_rules.rb.
require "bundler/setup"
require "json"
require "benchmark/ips"

IMPL = ENV.fetch("IMPL").to_sym
MODEL = %i[codegen model_rules model_plain].include?(IMPL)
TIME = Float(ENV.fetch("TIME", "2"))
WARMUP = Float(ENV.fetch("WARMUP", "1"))
CALLS = 10_000
ONLY_VALID = ENV["ONLY"] == "valid"
ONLY_CASE = ENV["CASE"]

case IMPL
when :codegen, :model_rules, :model_plain then require "adornment/model"
when :dry then require "dry/schema"
               require "dry/struct"
when :plain, :robust then nil
else abort "unknown IMPL #{IMPL}"
end
Adornment::Model.default_engine = IMPL == :codegen ? :codegen : IMPL.to_s.delete_prefix("model_").to_sym if MODEL

Dir[File.join(__dir__, "profiles", "*.rb")].each { |f| require f }
PROFILES = [Profiles::Flat, Profiles::Defaults, Profiles::Nested, Profiles::Array1000, *(Profiles::Lists if ENV["SHAPES"] == "1")].freeze

def outcome(result)
  ok = case IMPL
       when :codegen, :model_rules, :model_plain then !result.failure?
       when :dry then result.is_a?(Dry::Struct)
       when :plain, :robust then !result.instance_of?(Hash)
       end
  ok ? :ok : :error
end

# Fewer calls for heavy cases (a 1000-item input): warmup and measured calls scale down so each
# case measures about a second at most; per-call allocation counts do not depend on the count.
def allocations(call, input)
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  call.call(input)
  once = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  calls = (1.0 / [once, 1e-7].max).clamp(20, CALLS).to_i
  (calls / 5).clamp(10, 2_000).times { call.call(input) }
  GC.disable
  before = GC.stat(:total_allocated_objects)
  calls.times { call.call(input) }
  (GC.stat(:total_allocated_objects) - before).fdiv(calls)
ensure
  GC.enable
end

if ENV["CASES"] == "list"
  PROFILES.each { |profile| profile.cases(MODEL ? :model : IMPL).each { |name, (_, _, expected)| puts JSON.generate(case: name, valid: expected == :ok) } }
  exit
end

PROFILES.each do |profile|
  profile.cases(MODEL ? :model : IMPL).each do |name, (call, input, expected)|
    next if (ONLY_VALID && expected != :ok) || (ONLY_CASE && ONLY_CASE != name)

    got = outcome(call.call(input))
    abort "#{IMPL} #{name}: expected #{expected}, got #{got}" unless got == expected

    allocs = allocations(call, input)
    report = Benchmark.ips(quiet: true) do |x|
      x.config(time: TIME, warmup: WARMUP)
      x.report(name) { call.call(input) }
    end
    entry = report.entries.first
    puts JSON.generate(impl: IMPL, case: name, ips: entry.ips, error: entry.error_percentage, allocs: allocs)
  end
end

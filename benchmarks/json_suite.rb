# frozen_string_literal: true

# One process per case, round and JIT: ONLY="flat lax invalid" ruby [--yjit] json_suite.rb. Prints one JSON line
# per way of validating the case's JSON source (iterations per second, error, allocations). ONLY=list prints the
# cases. The ways:
#
# - "parse+validate":          klass.validate(JSON.parse(source))
# - "parse(freeze)+validate":  klass.validate(JSON.parse(source, freeze: true))
# - "validate_json":           klass.validate_json(source)
#
# Run through json.rb.
require "bundler/setup"
require "json"
require "benchmark/ips"
require "adornment/model"

TIME = Float(ENV.fetch("TIME", "2"))
WARMUP = Float(ENV.fetch("WARMUP", "1"))
Dir[File.join(__dir__, "profiles", "*.rb")].each { |f| require f }

SOURCES = {
  "flat lax valid (typed)" => [Profiles::Flat.model_classes[:lax], Profiles::Flat::TYPED, :ok],
  "flat lax valid (text)" => [Profiles::Flat.model_classes[:lax], Profiles::Flat::TEXT, :ok],
  "flat lax invalid" => [Profiles::Flat.model_classes[:lax], Profiles::Flat::INVALID, :error],
  "flat strict valid" => [Profiles::Flat.model_classes[:strict], Profiles::Flat::TYPED, :ok],
  "defaults lax valid (all given)" => [Profiles::Defaults.model_class, Profiles::Defaults::GIVEN, :ok],
  "defaults lax valid (defaults used)" => [Profiles::Defaults.model_class, Profiles::Defaults::MISSING, :ok],
  "nested lax valid" => [Profiles::Nested.model_class, Profiles::Nested::VALID, :ok],
  "nested lax invalid" => [Profiles::Nested.model_class, Profiles::Nested::INVALID, :error],
  "array 1000 lax valid" => [Profiles::Array1000.model_class, Profiles::Array1000::VALID, :ok],
  "array 1000 lax every item invalid" => [Profiles::Array1000.model_class, Profiles::Array1000::INVALID, :error]
}.freeze

WAYS = {
  "parse+validate" => ->(klass, source) { klass.validate(JSON.parse(source)) },
  "parse(freeze)+validate" => ->(klass, source) { klass.validate(JSON.parse(source, freeze: true)) },
  "validate_json" => ->(klass, source) { klass.validate_json(source) }
}.freeze

def allocations(call)
  calls = 200
  50.times { call.call }
  GC.disable
  before = GC.stat(:total_allocated_objects)
  calls.times { call.call }
  (GC.stat(:total_allocated_objects) - before).fdiv(calls)
ensure
  GC.enable
end

if ENV.fetch("ONLY") == "list"
  puts SOURCES.keys
  exit
end

SOURCES.slice(ENV.fetch("ONLY")).each do |name, (klass, source, expected)|
  results = WAYS.transform_values { |way| way.call(klass, source) }
  results.each do |way, result|
    got = result.failure? ? :error : :ok
    abort "#{name} #{way}: expected #{expected}, got #{got}" unless got == expected
    abort "#{name} #{way}: differs from parse+validate" unless result == results["parse+validate"]
  end
  WAYS.each do |way, call|
    run = -> { call.call(klass, source) }
    report = Benchmark.ips(quiet: true) do |x|
      x.config(time: TIME, warmup: WARMUP)
      x.report(name) { run.call }
    end
    entry = report.entries.first
    puts JSON.generate(impl: way, case: name, ips: entry.ips, error: entry.error_percentage, allocs: allocations(run))
  end
end

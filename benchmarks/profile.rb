# frozen_string_literal: true

# Where the time of a valid flat validation goes. Usage: ruby [--yjit] profile.rb
#
# 1. stackprof (cpu, raw, GC samples ignored) over the "flat lax valid" case, with the generated
#    method's samples split by line category. stackprof records a sample taken during GC at
#    once, but one taken in Ruby code only at the next interrupt check, which YJIT-compiled loops
#    rarely reach; with GC samples counted it reported ~96% GC and dropped most other samples.
#    So GC comes from section 3, and this section splits the Ruby samples only. Under YJIT the
#    line of a sample is the last one YJIT saved (at a call or an exit): approximate.
# 2. Ablation: variants of the generated method made from its own source (reads only; reads and
#    checks without allocating the instance; the whole method), timed with benchmark-ips. The
#    differences give the cost of each part.
# 3. GC: GC.stat(:time) over a timed loop.
require "bundler/setup"
require "json"
require "benchmark/ips"
require "stackprof"
require "adornment/model"
require_relative "profiles/flat"

klass = Class.new do
  include Adornment::Model[mode: :lax, extra: :forbid]
  Field(Integer, gt: 0)
  attr_reader :id
  Field(String, min_length: 1, max_length: 50)
  attr_reader :name
  Field(String, pattern: /@/)
  attr_reader :email
  Field(Integer, ge: 0, le: 150)
  attr_reader :age
  Field(Adornment::Model::Boolean)
  attr_reader :active
end
klass.__model_compile!
INPUTS = { "mutable strings" => JSON.parse(Profiles::Flat::TYPED),
           "frozen strings" => JSON.parse(Profiles::Flat::TYPED, freeze: true) }.freeze
source = klass.__model_source.lines
method_lines = source.each_index.select { |i| source[i].start_with?("def self.__model_validate_str") }
first = method_lines.first
last = first + source[first..].index { |l| l.start_with?("end") }

CATEGORIES = {
  read: /= input\[|input\.key\?/,
  checks: /instance_of\?|elsif !\(|\.coerce\(|\(errors \|\|= \[\]\)|^\s*(if|elsif|else|end)\b|seen/,
  build: /allocate\.__model_init|dup\.freeze/
}.freeze
def category(line) = CATEGORIES.find { |_, re| re.match?(line) }&.first || :other

puts "#{RUBY_DESCRIPTION}\n\n"

# --- 1. stackprof -------------------------------------------------------------------------------
INPUTS.each do |label, input|
  200_000.times { klass.validate(input) }
  profile = StackProf.run(mode: :cpu, interval: 10, raw: true, ignore_gc: true) { 30_000_000.times { klass.validate(input) } }
  total = profile[:samples]
  gen = profile[:frames].values.find { |f| f[:file].to_s.start_with?("(adornment-model)") && f[:name].include?("__model_validate_str") }
  init = profile[:frames].values.find { |f| f[:name].to_s.include?("__model_init") }
  by_category = Hash.new(0)
  gen&.fetch(:lines, {})&.each do |line, (self_samples, _)|
    by_category[category(source[line - 1].to_s)] += self_samples if line.between?(first + 1, last + 1)
  end
  by_category[:build] += init[:samples] if init
  others = profile[:frames].values.reject { |f| f.equal?(gen) || f.equal?(init) }
                           .sort_by { |f| -f[:samples] }.first(4).map { |f| "#{f[:name]} #{(100.0 * f[:samples] / total).round(1)}%" }
  puts "stackprof, #{label}: #{total} samples (GC ignored), share of all samples:"
  by_category.sort_by { -_2 }.each { |name, n| puts format("  %-8s %5.1f%%", name, 100.0 * n / total) }
  puts "  outside the generated methods: #{others.join(', ')}"
end

# --- 2. ablation --------------------------------------------------------------------------------
def variant(klass, body)
  copy = Class.new
  init = klass.__model_source[/^def __model_init.*?^end\n/m]
  copy.class_eval(init)
  (Adornment::Model::Engines::Codegen::Compiler::SHARED.keys + [Adornment::Model::Engines::Codegen::Part.fetch(:str).table]).each { |c| copy.const_set(c, klass.const_get(c)) }
  copy.class_eval("# frozen_string_literal: true\n#{body}") # as the generated source: literal keys stay opt_aref_with
  copy
end
body = source[first..last].join.sub("def self.__model_validate_str(input)", "def self.run(input)")
reads = "def self.run(input)\n#{source[first..last].grep(/= input\[/).join}  nil\nend\n"
no_build = body.gsub(/^.*dup\.freeze.*\n/, "").sub(/allocate\.__model_init\(.*\)/, "nil")
no_copies = body.gsub(/^.*dup\.freeze.*\n/, "")
variants = { "reads only" => variant(klass, reads), "reads + checks" => variant(klass, no_build),
             "reads + checks + instance" => variant(klass, no_copies), "whole method" => klass }

puts "\nablation (benchmark-ips, ns per call):"
INPUTS.each do |label, input|
  variants.each_value { |v| v.respond_to?(:run) ? v.run(input) : v.validate(input) }
  report = Benchmark.ips(quiet: true) do |x|
    x.config(time: 2, warmup: 1)
    variants.each { |name, v| v.respond_to?(:run) ? x.report(name) { v.run(input) } : x.report(name) { v.validate(input) } }
  end
  ns = report.entries.to_h { |e| [e.label, 1e9 / e.ips] }
  steps = [["hash reads", ns["reads only"]], ["checks", ns["reads + checks"] - ns["reads only"]],
           ["allocation, ivar sets, freeze", ns["reads + checks + instance"] - ns["reads + checks"]],
           ["string copies", ns["whole method"] - ns["reads + checks + instance"]]]
  puts "  #{label}: whole method #{ns['whole method'].round(1)} ns"
  steps.each { |name, n| puts format("    %-38s %6.1f ns  %5.1f%%", name, n, 100 * n / ns["whole method"]) }
end

# --- 3. GC ---------------------------------------------------------------------------------------
puts "\nGC time (GC.stat(:time)) over 5,000,000 calls:"
INPUTS.each do |label, input|
  GC.start
  before = GC.stat(:time)
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
  5_000_000.times { klass.validate(input) }
  wall = Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond) - started
  gc = GC.stat(:time) - before
  puts format("  %-16s %5d ms of %5d ms (%4.1f%%)", label, gc, wall, 100.0 * gc / wall)
end

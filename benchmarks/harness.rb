# frozen_string_literal: true

# Shared by run.rb and check_ratio.rb: runs suite.rb (one process per implementation, round and
# JIT; rounds outermost, so slow drift of the machine spreads over every implementation) and
# aggregates rounds into means.
require "digest"
require "json"
require "rbconfig"

module Harness
  GEMFILE = File.join(__dir__, "Gemfile")
  SUITE = File.join(__dir__, "suite.rb")
  RESULTS = File.join(__dir__, "results", "#{RUBY_VERSION}-#{RUBY_PLATFORM}.json")
  # The implementations that are not this gem: their speed changes only with what {key} covers.
  BASELINES = %w[dry plain].freeze
  JITS = { "interpreter" => [], "YJIT" => ["--yjit"] }.freeze

  module_function

  # Prints the results of one process to stderr, for whoever watches the run.
  def progress(out, jit, round)
    out.each_line do |line|
      row = JSON.parse(line)
      warn format("round %d  %-11s  %-24s  %-46s %9s/s  %.1f objects", round + 1, jit, row["impl"], row["case"], fmt_ips(row["ips"]), row["allocs"])
    end
  end

  # What a baseline's results depend on: the Ruby, the processor, the benchmark's code and the versions of dry.
  # @return [String]
  def key
    cpu = File.exist?("/proc/cpuinfo") ? File.read("/proc/cpuinfo")[/^model name.*/] : `sysctl -n machdep.cpu.brand_string`
    code = [SUITE, *Dir[File.join(__dir__, "profiles", "*.rb")]].sort.map { |file| File.read(file) }
    gems = File.read("#{GEMFILE}.lock").scan(/^    (?:dry-|benchmark-ips).*/)
    Digest::SHA256.hexdigest([RUBY_VERSION, RUBY_REVISION, RUBY_PLATFORM, cpu, *code, *gems].join("\0"))[0, 16]
  end

  # With REUSE=1: the baselines' rows from run.rb's last results, instead of measuring them again. A baseline
  # measured with another {key} is left out, so it is measured.
  # @return [Array<Hash>]
  def reused(impls)
    return [] unless ENV["REUSE"] == "1"

    current = key
    stored = File.exist?(RESULTS) ? JSON.parse(File.read(RESULTS)) : []
    rows = stored.select { |r| (BASELINES & impls).include?(r["impl"]) && r["key"] == current }
    warn "reused: #{rows.map { |r| "#{r['impl']} (#{r['date']})" }.uniq.join(', ')}" if rows.any?
    missing = (BASELINES & impls) - rows.map { |r| r["impl"] }
    warn "measured, for there are no results from this Ruby, processor and benchmark code: #{missing.join(', ')}" if missing.any?
    rows
  end

  # @return [Array<Hash>] one row per round, JIT, implementation and case; a baseline's rows say when and with
  #   which {key} they were measured
  def measure(impls, rounds:, env: {})
    rows = reused(impls)
    impls -= rows.map { |r| r["impl"] }
    stamp = { "key" => key, "date" => Time.now.utc.strftime("%Y-%m-%d") }
    rounds.times do |round|
      JITS.each do |jit, flags|
        impls.each do |impl|
          out = IO.popen({ "IMPL" => impl, "BUNDLE_GEMFILE" => GEMFILE }.merge(env), [RbConfig.ruby, *flags, SUITE], &:read)
          abort "suite.rb failed for #{impl} (#{jit}, round #{round + 1})" unless $?.success?
          progress(out, jit, round)
          stamped = BASELINES.include?(impl) ? stamp : {}
          out.each_line { |line| rows << JSON.parse(line).merge("jit" => jit, "round" => round + 1, **stamped) }
        end
      end
    end
    rows
  end

  # @return [Hash{Array(jit, case, impl) => Hash}] mean ips, its error (% of the mean: the sample
  #   standard deviation across rounds, or the largest benchmark-ips error of a round when that
  #   is larger), mean allocations, and the number of rounds
  def aggregate(rows)
    rows.group_by { |r| [r["jit"], r["case"], r["impl"]] }.transform_values do |list|
      ips = list.map { |r| r["ips"] }
      mean = ips.sum / ips.size
      sd = ips.size > 1 ? Math.sqrt(ips.sum { |x| (x - mean)**2 } / (ips.size - 1)) : 0.0
      error = [100.0 * sd / mean, list.map { |r| r["error"] }.max].max
      { "ips" => mean, "error" => error, "allocs" => list.sum { |r| r["allocs"] } / list.size, "rounds" => list.size }
    end
  end

  def fmt_ips(ips)
    if ips >= 1_000_000 then format("%.2fM", ips / 1e6)
    elsif ips >= 10_000 then format("%.0fk", ips / 1e3)
    elsif ips >= 1_000 then format("%.1fk", ips / 1e3)
    else format("%.0f", ips)
    end
  end
end

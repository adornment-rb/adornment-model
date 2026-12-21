# frozen_string_literal: true

# Shared by run.rb and check_ratio.rb: runs suite.rb (one process per implementation, round and
# JIT; rounds outermost, so slow drift of the machine spreads over every implementation) and
# aggregates rounds into means.
require "json"
require "rbconfig"

module Harness
  GEMFILE = File.join(__dir__, "Gemfile")
  SUITE = File.join(__dir__, "suite.rb")
  JITS = { "interpreter" => [], "YJIT" => ["--yjit"] }.freeze

  module_function

  # @return [Array<Hash>] one row per round, JIT, implementation and case
  def measure(impls, rounds:, env: {})
    rows = []
    rounds.times do |round|
      JITS.each do |jit, flags|
        impls.each do |impl|
          out = IO.popen({ "IMPL" => impl, "BUNDLE_GEMFILE" => GEMFILE }.merge(env), [RbConfig.ruby, *flags, SUITE], &:read)
          abort "suite.rb failed for #{impl} (#{jit}, round #{round + 1})" unless $?.success?
          out.each_line { |line| rows << JSON.parse(line).merge("jit" => jit, "round" => round + 1) }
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

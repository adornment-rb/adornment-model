# frozen_string_literal: true

# This working tree against a published version of the gem (installed: `gem install adornment-model -v ...`):
# codegen.rb for each, interleaved, without and with YJIT, ROUNDS rounds (default 3). Every profile runs in a
# process of its own: under YJIT, codegen.rb's loops can measure a later profile at the interpreter's speed.
# Writes results/compare-<version>-<ruby version>.md.
# Usage: ruby compare.rb 0.1.0   (env: ROUNDS=3 TIME=0.5)
require_relative "harness"

VERSION = ARGV.fetch(0)
ROUNDS = Integer(ENV.fetch("ROUNDS", "3"))
RUNS = [*%w[flat nested patterns recursive array map lists any].map { |profile| ["^#{profile} ", "runtime"] }, [nil, "compile", "require"]].freeze
SIDES = { "before" => File.join(Gem::Specification.find_by_name("adornment-model", VERSION).full_gem_path, "lib"),
          "after" => File.expand_path("../lib", __dir__) }.freeze

rows = []
ROUNDS.times do |round|
  Harness::JITS.each do |jit, flags|
    RUNS.product(SIDES.to_a).each do |(only, *parts), (side, lib)|
      env = { "BUNDLE_GEMFILE" => Harness::GEMFILE, "LIB" => lib, "TIME" => ENV.fetch("TIME", "0.5"), "ONLY" => only }
      out = IO.popen(env, [RbConfig.ruby, "-W0", *flags, "-rbundler/setup", File.join(__dir__, "codegen.rb"), *parts], &:read)
      abort "codegen.rb failed (#{side}, #{jit}, round #{round + 1})" unless $?.success?
      out.each_line do |line|
        rows << (row = JSON.parse(line).merge("jit" => jit, "side" => side))
        speed = row["ips"] ? "#{Harness.fmt_ips(row['ips'])}/s" : "#{row['ms'].round(1)} ms"
        warn format("round %d  %-11s  %-6s  %-34s %12s", round + 1, jit, side, row["case"], speed)
      end
    end
  end
end

median = ->(list) { list.sort[list.size / 2] }
cell = lambda do |name, side, jit, key|
  median.call(rows.select { |r| r["case"] == name && r["side"] == side && r["jit"] == jit }.map { |r| r.fetch(key) })
end
md = +"Ruby #{RUBY_VERSION} (#{RUBY_PLATFORM}), #{Time.now.utc.strftime('%Y-%m-%d')}: before = #{VERSION}, after = this version. Medians of #{ROUNDS} rounds, interleaved.\n"
md << "\n| case | interp. before | interp. after | ratio | YJIT before | YJIT after | ratio | objects before → after |\n|---|#{'---|' * 7}\n"
rows.select { |r| r["part"] == "runtime" }.map { |r| r["case"] }.uniq.each do |name|
  speeds = Harness::JITS.keys.map do |jit|
    before, after = SIDES.keys.map { |side| cell.call(name, side, jit, "ips") }
    "#{Harness.fmt_ips(before)} | #{Harness.fmt_ips(after)} | #{format('%.2fx', after / before)}"
  end
  objects = SIDES.keys.map { |side| cell.call(name, side, "interpreter", "allocs").round }.uniq
  md << "| #{name} | #{speeds.join(' | ')} | #{objects.join(' → ')} |\n"
end
md << "\n| case (ms) | interp. before | interp. after | YJIT before | YJIT after |\n|---|---|---|---|---|\n"
rows.select { |r| r["part"] != "runtime" }.map { |r| r["case"] }.uniq.each do |name|
  md << "| #{name} | #{Harness::JITS.keys.flat_map { |jit| SIDES.keys.map { |side| format('%.1f', cell.call(name, side, jit, 'ms')) } }.join(' | ')} |\n"
end
File.write(File.join(__dir__, "results", "compare-#{VERSION}-#{RUBY_VERSION}-#{RUBY_PLATFORM}.md"), md)
puts md

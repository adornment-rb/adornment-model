# frozen_string_literal: true

# The speed gate of a refactoring: adornment-model against itself at a baseline commit, with an
# A/A column (the baseline against itself) as the noise band.
#
#   ruby benchmarks/gate.rb                  # B = this working tree
#   AFTER=3f10b5a ruby benchmarks/gate.rb    # B = adornment-model at that commit
#   ENGINE=plain ruby benchmarks/gate.rb     # B compiles every class with that engine
#
# The baseline (A) is adornment-model at BASELINE_REV (7c1f53d: Optional[T]; the gate covers the
# YJIT fixes, Any and Map against it). Cases of types the baseline lacks (`Any`, `Map`) run on B
# only and are reported for information, unjudged. A and an AFTER revision are git worktrees under
# tmp/gate/ (gitignored), created when missing, so the command needs no other checkout and later
# commits never change what it measures. Every side runs this tree's
# gate_suite.rb with benchmarks/Gemfile; only the library's lib directory differs.
#
# Per round and JIT (interpreter, YJIT), one gate_suite.rb process each for the baseline (A),
# the measured tree (B) and the baseline again (A'), in an order rotated every round so drift
# spreads over all three. ROUNDS=5 rounds. Before each process the load average must be at most
# MAX_LOAD (1.5): it waits, then aborts after WAIT seconds (600).
#
# Per case: the median over rounds of B/A and of A'/A. A case passes when its B/A median is at
# least the lowest A'/A ratio of any round (the A/A band's floor, capped at 1.0), and B allocates
# what A does (to 0.1 objects per call). A case whose A'/A median is outside 1 ± NOISE (0.03) is
# noisy: the machine moved under it, so it is not judged, and is listed to run again (ONLY=).
# Writes results/gate-<ruby>-<platform>[-<AFTER>][-<ENGINE>].{json,md}; the rows so far go to
# the .json.partial after every process, and RESUME=1 continues from it. ONLY=<regexp> runs only
# the cases whose name matches (a rerun of noisy ones); RENDER=1 renders the .json again.
require "json"
require "open3"
require "rbconfig"

ROUNDS = Integer(ENV.fetch("ROUNDS", "5"))
MAX_LOAD = Float(ENV.fetch("MAX_LOAD", "1.5"))
WAIT = Integer(ENV.fetch("WAIT", "600"))
NOISE = Float(ENV.fetch("NOISE", "0.03"))
ONLY = ENV.fetch("ONLY", nil)
BASELINE_REV = ENV.fetch("BASELINE_REV", "7c1f53d")
AFTER = ENV.fetch("AFTER", nil)
ENGINE = ENV.fetch("ENGINE", nil)
GEM = File.expand_path("..", __dir__)
REPO = IO.popen(["git", "-C", GEM, "rev-parse", "--show-toplevel"], &:read).chomp

# A detached worktree of `rev` under tmp/gate/, made when missing (a stale registration, such as
# a worktree whose directory was wiped, is pruned first).
# @return [String] the worktree's directory
def worktree(rev)
  sha = IO.popen(["git", "-C", REPO, "rev-parse", "--verify", "--short=12", "#{rev}^{commit}"], err: File::NULL, &:read).chomp
  abort "unknown revision #{rev}" if sha.empty?
  dir = File.join(GEM, "tmp", "gate", sha)
  return dir if File.exist?(File.join(dir, ".git"))

  system("git", "-C", REPO, "worktree", "prune", exception: true)
  system("git", "-C", REPO, "worktree", "add", "--quiet", "--detach", dir, sha, exception: true)
  dir
end

BASELINE = File.join(worktree(BASELINE_REV), "adornment-model")
MEASURED = AFTER ? File.join(worktree(AFTER), "adornment-model") : GEM
IMPLS = {
  "A" => { "LIB" => File.join(BASELINE, "lib"), "ENGINE" => nil },
  "B" => { "LIB" => File.join(MEASURED, "lib"), "ENGINE" => ENGINE },
  "A'" => { "LIB" => File.join(BASELINE, "lib"), "ENGINE" => nil }
}.freeze
JITS = { "interpreter" => [], "yjit" => ["--yjit"] }.freeze

def load_average = Float(`sysctl -n vm.loadavg`[/[\d.]+/] || `cat /proc/loadavg`[/[\d.]+/])

def wait_for_quiet
  waited = 0
  until (load = load_average) <= MAX_LOAD
    abort "load average #{load} stayed above #{MAX_LOAD} for #{WAIT}s; no numbers recorded" if waited >= WAIT

    sleep 10
    waited += 10
  end
  load
end

def run(impl, jit)
  load = wait_for_quiet
  env = IMPLS.fetch(impl).merge("BUNDLE_GEMFILE" => File.join(__dir__, "Gemfile"), "RUBYOPT" => "", "ONLY" => ONLY)
  out, status = Open3.capture2e(env, RbConfig.ruby, *JITS.fetch(jit), "-rbundler/setup", File.join(__dir__, "gate_suite.rb"))
  abort "#{impl} #{jit} failed:\n#{out}" unless status.success?
  out.lines.filter_map { |line| JSON.parse(line).merge("impl" => impl, "jit" => jit, "load" => load) if line.start_with?("{") }
end

def median(values) = values.sort[values.size / 2]

version = "#{RUBY_VERSION}-#{RUBY_PLATFORM}#{"-#{AFTER}" if AFTER}#{"-#{ENGINE}" if ENGINE}#{'-only' if ONLY}"
results = File.join(__dir__, "results")
json = File.join(results, "gate-#{version}.json")
rows = if ENV["RENDER"] == "1"
         JSON.parse(File.read(json))
       else
         order = IMPLS.keys
         partial = "#{json}.partial"
         all = ENV["RESUME"] == "1" && File.exist?(partial) ? JSON.parse(File.read(partial)) : []
         done = all.map { |r| [r["round"], r["jit"], r["impl"]] }.uniq
         ROUNDS.times do |round|
           JITS.each_key do |jit|
             order.rotate(round).each do |impl|
               next if done.include?([round, jit, impl])

               warn "round #{round + 1}/#{ROUNDS} #{jit} #{impl}"
               all.concat(run(impl, jit).map { |row| row.merge("round" => round) })
               File.write(partial, JSON.generate(all))
             end
           end
         end
         File.write(json, JSON.pretty_generate(all))
         File.delete(partial) if File.exist?(partial)
         all
       end

by = rows.group_by { |r| [r["jit"], r["case"]] }
failures = []
noisy = []
md = +"Ruby #{RUBY_VERSION} (#{RUBY_PLATFORM}), #{ROUNDS} rounds, A = adornment-model at #{BASELINE_REV}, " \
     "B = #{AFTER ? "adornment-model at #{AFTER}" : 'the working tree'}#{" with engine: :#{ENGINE}" if ENGINE}, " \
     "load ≤ #{MAX_LOAD} (max seen #{rows.map { |r| r['load'] }.max}).\n" \
     "B/A and A'/A: medians over rounds of the per-round ratios; band floor: the lowest A'/A of any round; " \
     "noisy: A'/A median outside 1 ± #{NOISE} (not judged).\n"
JITS.each_key do |jit|
  md << "\n### #{jit}\n\n| case | A ips | B ips | B/A | A'/A | band floor | allocs A / B | |\n|---|---|---|---|---|---|---|---|\n"
  info = []
  by.keys.select { |j, _| j == jit }.map(&:last).uniq.each do |name|
    cell = by.fetch([jit, name]).group_by { |r| r["impl"] }
    # A case only B ran (a type the baseline lacks): information, not judged.
    next info << [name, cell.fetch("B")] unless cell.key?("A")

    per_round = ->(impl) { cell.fetch(impl).sort_by { |r| r["round"] }.map { |r| r["ips"] } }
    a = per_round.("A")
    ba = per_round.("B").zip(a).map { |b, x| b / x }
    aa = per_round.("A'").zip(a).map { |b, x| b / x }
    floor = [aa.min, 1.0].min
    allocs = %w[A B].map { |impl| median(cell.fetch(impl).map { |r| r["allocs"] }).round(1) }
    ok = median(ba) >= floor && allocs[0] == allocs[1]
    verdict = if (median(aa) - 1.0).abs > NOISE then "noisy"
              elsif ok then "pass"
              else "FAIL"
              end
    noisy << name if verdict == "noisy"
    failures << "#{jit} #{name}" if verdict == "FAIL"
    md << format("| %s | %.0f | %.0f | %.3f | %.3f | %.3f | %s / %s | %s |\n", name, median(a), median(per_round.("B")), median(ba),
                 median(aa), floor, *allocs, verdict)
  end
  next if info.empty?

  md << "\nInformation only (the baseline has no such type): B, median over rounds.\n\n| case | B ips | allocs per call |\n|---|---|---|\n"
  info.each { |name, b| md << format("| %s | %.0f | %.1f |\n", name, median(b.map { |r| r["ips"] }), median(b.map { |r| r["allocs"] })) }
end
md << "\n#{failures.empty? ? 'Gate: pass' : "Gate: FAIL (#{failures.size}): #{failures.join(', ')}"}" \
      "#{" (noisy, not judged: #{noisy.size} rows)" unless noisy.empty?}\n"
md << "Rerun the noisy cases: ONLY='\A(#{noisy.uniq.map { |n| Regexp.escape(n) }.join('|')})\z'\n" unless noisy.empty?
File.write(json.sub(/\.json\z/, ".md"), md)
puts md
exit(failures.empty? ? 0 : 1)

# frozen_string_literal: true

# adornment-model only: what a change to the code generator could move.
#   runtime   validate / validate_json / new on flat, nested, recursive and 1000-item profiles, and on
#             maps, lists of lists and `Any` values, valid and invalid input, and to_h / to_wire /
#             validate_to_h on valid input: iterations per second (benchmark-ips) and objects per call
#   json      the trusted __model_json_* against __model_validate_* on the same JSON.parse output
#             (freeze: true, as validate_json parses), per profile
#   compile   compiling 1, 50 and 500 fresh classes (the gem already loaded): ms and objects
#   require   `require "adornment/model"` in a fresh process: ms and objects
# Prints one JSON line per measurement. Usage (from the gem's directory):
#   BUNDLE_GEMFILE=benchmarks/Gemfile bundle exec ruby [--yjit] benchmarks/codegen.rb [PART ...]
# with PART among runtime, json, compile, require (default: all). Env: TIME= (seconds per
# benchmark-ips window, default 1), LIB= (a lib directory to load instead of the gem's own),
# ONLY= (a regexp: only the runtime and json cases whose name matches).
$LOAD_PATH.unshift(ENV["LIB"]) if ENV["LIB"]
require "json"
require "benchmark/ips"
require "rbconfig"

PARTS = ARGV.empty? ? %w[runtime json compile require] : ARGV
TIME = Float(ENV.fetch("TIME", "1"))
JIT = defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled? ? "yjit" : "interpreter"

if PARTS.include?("require")
  # Before anything loads the gem: a fresh process per sample, the median of 7.
  probe = <<~'RUBY'
    $LOAD_PATH.unshift(ENV["LIB"]) if ENV["LIB"]
    require "json"
    before = GC.stat(:total_allocated_objects)
    t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    require "adornment/model"
    ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1000
    print [ms, GC.stat(:total_allocated_objects) - before].join(" ")
  RUBY
  samples = Array.new(7) { IO.popen([RbConfig.ruby, "-W0", *(JIT == "yjit" ? ["--yjit"] : []), "-rbundler/setup", "-e", probe], &:read).split.map(&:to_f) }
  ms, objects = samples.sort_by(&:first)[3]
  puts JSON.generate(part: "require", jit: JIT, case: "require", ms: ms, objects: objects)
end

require "adornment/model"

module Bench
  module_function

  def dto(**config, &body)
    klass = Class.new
    klass.include(Adornment::Model[**config])
    klass.class_eval(&body) if body
    klass
  end

  def flat
    dto(extra: :forbid) do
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
  end

  def nested
    geo = dto(extra: :forbid) do
      Field(Float, ge: -90.0, le: 90.0)
      attr_reader :lat
      Field(Float, ge: -180.0, le: 180.0)
      attr_reader :lng
    end
    address = dto(extra: :forbid) do
      Field(String, min_length: 1)
      attr_reader :street
      Field(String)
      attr_reader :city
      Field(geo)
      attr_reader :geo
    end
    dto(extra: :forbid) do
      Field(String, min_length: 1, max_length: 50)
      attr_reader :name
      Field(address)
      attr_reader :address
    end
  end

  def recursive
    dto do
      Field(Integer, gt: 0)
      attr_reader :v
      Field(Adornment::Model::List[self], default: [])
      attr_reader :kids
    end
  end

  def array
    item = dto(extra: :forbid) do
      Field(String, pattern: /\A[A-Z0-9-]+\z/)
      attr_reader :sku
      Field(Integer, gt: 0)
      attr_reader :qty
      Field(Float, ge: 0.0)
      attr_reader :price
    end
    dto(extra: :forbid) do
      Field(Adornment::Model::List[item], max_items: 5000)
      attr_reader :items
    end
  end

  # Two pattern fields: every `pattern:` check is a begin/rescue of Regexp::TimeoutError.
  def patterns
    dto(extra: :forbid) do
      Field(String, pattern: /\A[A-Z]{3}-\d{4}\z/)
      attr_reader :code
      Field(String, pattern: /\A[^@\s]+@[^@\s]+\.[a-z]+\z/)
      attr_reader :email
    end
  end

  def map
    price = dto(extra: :forbid) do
      Field(Integer, gt: 0)
      attr_reader :cents
      Field(String, in: %w[EUR USD])
      attr_reader :currency
    end
    dto(extra: :forbid) do
      Field(Adornment::Model::Map[String, Integer])
      attr_reader :stock
      Field(Adornment::Model::Map[String, price], max_entries: 100)
      attr_reader :prices
    end
  end

  # Lists of lists, and items that may be nil.
  def lists
    dto(extra: :forbid) do
      Field(Adornment::Model::List[Adornment::Model::List[Integer]])
      attr_reader :grid
      Field(Adornment::Model::List[Adornment::Model::Optional[String]])
      attr_reader :notes
    end
  end

  def any
    dto(extra: :forbid) do
      Field(Integer)
      attr_reader :id
      Field(Adornment::Model::Any)
      attr_reader :data
    end
  end

  tree = ->(d, v) { { "v" => v, "kids" => d.zero? ? [] : Array.new(3) { tree.(d - 1, v) } } }
  # profile => [class builder, valid input, invalid input] (JSON-able Hashes, string keys)
  PROFILES = {
    "flat" => [method(:flat), { "id" => 42, "name" => "Ada Lovelace", "email" => "ada@example.com", "age" => 36, "active" => true },
               { "id" => 0, "name" => "", "email" => "nope", "age" => 200, "active" => "maybe" }],
    "nested" => [method(:nested), { "name" => "Ada", "address" => { "street" => "1 Main St", "city" => "London", "geo" => { "lat" => 51.5, "lng" => -0.1 } } },
                 { "name" => "Ada", "address" => { "street" => "", "city" => 7, "geo" => { "lat" => 99.0, "lng" => -999.0 } } }],
    "patterns" => [method(:patterns), { "code" => "ABC-1234", "email" => "ada@example.com" }, { "code" => "abc-12", "email" => "nope" }],
    "recursive" => [method(:recursive), tree.(4, 1), tree.(4, 0)], # 121 nodes; invalid: every v is 0
    "array 1000" => [method(:array), { "items" => Array.new(1000) { |i| { "sku" => "SKU-#{i}", "qty" => 1 + (i % 5), "price" => 9.99 } } },
                     { "items" => Array.new(1000) { |i| { "sku" => "bad sku #{i}", "qty" => 0, "price" => 9.99 } } }],
    "map" => [method(:map), { "stock" => (1..10).to_h { |i| ["sku-#{i}", i] }, "prices" => (1..10).to_h { |i| ["sku-#{i}", { "cents" => i, "currency" => "EUR" }] } },
              { "stock" => (1..10).to_h { |i| ["sku-#{i}", "x"] }, "prices" => (1..10).to_h { |i| ["sku-#{i}", { "cents" => 0, "currency" => "EUR" }] } }],
    "lists" => [method(:lists), { "grid" => Array.new(10) { (1..10).to_a }, "notes" => ["a", nil] * 10 },
                { "grid" => Array.new(10) { [1, "x", 3] }, "notes" => [1, nil] * 10 }],
    "any" => [method(:any), { "id" => 1, "data" => { "tags" => %w[a b], "rows" => Array.new(10) { |i| { "k" => i, "v" => "text" } } } },
              { "id" => "x", "data" => { "tags" => %w[a b] } }]
  }.freeze

  def symbolize(value)
    case value
    when Hash then value.to_h { |k, v| [k.to_sym, symbolize(v)] }
    when Array then value.map { |v| symbolize(v) }
    else value
    end
  end

  # Objects allocated per call: GC off, after warmup calls (YJIT compiles during them).
  def allocations(&call)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    call.call
    calls = (0.5 / [Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, 1e-7].max).clamp(20, 10_000).to_i
    calls.times { call.call }
    GC.disable
    before = GC.stat(:total_allocated_objects)
    calls.times { call.call }
    (GC.stat(:total_allocated_objects) - before).fdiv(calls)
  ensure
    GC.enable
  end

  def ips(&call)
    entry = Benchmark.ips(quiet: true) do |x|
      x.config(time: TIME, warmup: [TIME / 2, 0.5].min)
      x.report("x", &call)
    end.entries.first
    [entry.ips, entry.error_percentage]
  end

  ONLY = ENV["ONLY"] && Regexp.new(ENV["ONLY"])

  def emit(part, name, call)
    return if ONLY && !ONLY.match?(name)

    allocs = allocations(&call)
    ips, error = ips(&call)
    puts JSON.generate(part: part, jit: JIT, case: name, ips: ips, error: error, allocs: allocs)
  end
end

if PARTS.include?("runtime") || PARTS.include?("json")
  Bench::PROFILES.each do |profile, (build, valid, invalid)|
    klass = build.call
    { "valid" => valid, "invalid" => invalid }.each do |validity, input|
      source = JSON.generate(input)
      parsed = JSON.parse(source, freeze: true)
      symbols = Bench.symbolize(input)
      expected = validity == "valid"
      checks = [klass.validate(input), klass.validate_json(source), klass.__model_json_str(parsed), klass.__model_validate_str(parsed)]
      abort "#{profile} #{validity}: unexpected outcome" unless checks.all? { |r| r.failure? != expected }

      if PARTS.include?("runtime")
        Bench.emit("runtime", "#{profile} #{validity} validate", -> { klass.validate(input) })
        Bench.emit("runtime", "#{profile} #{validity} validate_json", -> { klass.validate_json(source) })
        if expected
          Bench.emit("runtime", "#{profile} #{validity} new", -> { klass.new(**symbols) })
          instance = klass.validate(input)
          Bench.emit("runtime", "#{profile} #{validity} to_h", -> { instance.to_h })
          Bench.emit("runtime", "#{profile} #{validity} to_wire", -> { instance.to_wire })
          Bench.emit("runtime", "#{profile} #{validity} validate_to_h", -> { klass.validate_to_h(input) })
        else
          Bench.emit("runtime", "#{profile} #{validity} new", lambda do
            klass.new(**symbols)
          rescue Adornment::Model::ValidationError
            nil
          end)
        end
      end
      if PARTS.include?("json")
        Bench.emit("json", "#{profile} #{validity} __model_json_str", -> { klass.__model_json_str(parsed) })
        Bench.emit("json", "#{profile} #{validity} __model_validate_str", -> { klass.__model_validate_str(parsed) })
      end
    end
  end
end

if PARTS.include?("compile")
  # Fresh classes each round (a compiled class stays compiled): every profile's classes, cycled
  # until the count is reached; only __model_compile! is timed. The median of 5 rounds.
  builders = Bench::PROFILES.values.map(&:first)
  [1, 50, 500].each do |count|
    rounds = Array.new(5) do
      classes = Array.new(count) { |i| builders[i % builders.size].call }
      GC.start
      before = GC.stat(:total_allocated_objects)
      t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      classes.each(&:__model_compile!)
      [(Process.clock_gettime(Process::CLOCK_MONOTONIC) - t) * 1000, GC.stat(:total_allocated_objects) - before]
    end
    ms, objects = rounds.sort_by(&:first)[2]
    puts JSON.generate(part: "compile", jit: JIT, case: "compile #{count}", ms: ms, objects: objects)
  end
end

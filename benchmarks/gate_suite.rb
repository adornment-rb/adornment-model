# frozen_string_literal: true

# One adornment-model per process, for gate.rb: LIB=<its lib dir> ruby [--yjit] gate_suite.rb.
# The same classes and inputs for the baseline and the measured tree: validate, validate!,
# validate_json, new and to_h on flat, nested, patterns, recursive and 1000-item profiles, valid
# and invalid input.
# Prints one JSON line per case: iterations per second, its error, objects allocated per call.
$LOAD_PATH.unshift(ENV.fetch("LIB"))
require "json"
require "benchmark/ips"
require "adornment/model"
lib = File.realpath(ENV.fetch("LIB"))
abort "gate_suite: adornment/model was not loaded from #{lib}" unless $LOADED_FEATURES.any? { |f| File.realpath(f).start_with?("#{lib}/") rescue false } # rubocop:disable Style/RescueModifier

Model = Adornment::Model
# ENGINE=<name>: the engine every class compiles with (default: the default engine).
Model.default_engine = ENV.fetch("ENGINE").to_sym if ENV["ENGINE"]
TIME = Float(ENV.fetch("TIME", "1"))

module GateSuite
  module_function

  def model(**config, &body)
    klass = Class.new
    klass.include(Model[**config])
    klass.class_eval(&body) if body
    klass
  end

  def flat
    model(extra: :forbid) do
      Field(Integer, gt: 0)
      attr_reader :id
      Field(String, min_length: 1, max_length: 50)
      attr_reader :name
      Field(String, pattern: /@/)
      attr_reader :email
      Field(Integer, ge: 0, le: 150)
      attr_reader :age
      Field(Model::Boolean)
      attr_reader :active
    end
  end

  def nested
    geo = model(extra: :forbid) do
      Field(Float, ge: -90.0, le: 90.0)
      attr_reader :lat
      Field(Float, ge: -180.0, le: 180.0)
      attr_reader :lng
    end
    address = model(extra: :forbid) do
      Field(String, min_length: 1)
      attr_reader :street
      Field(String)
      attr_reader :city
      Field(geo)
      attr_reader :geo
    end
    model(extra: :forbid) do
      Field(String, min_length: 1, max_length: 50)
      attr_reader :name
      Field(address)
      attr_reader :address
    end
  end

  def patterns
    model(extra: :forbid) do
      Field(String, pattern: /\A[A-Z]{3}-\d{4}\z/)
      attr_reader :code
      Field(String, pattern: /\A[^@\s]+@[^@\s]+\.[a-z]+\z/)
      attr_reader :email
    end
  end

  def recursive
    model do
      Field(Integer, gt: 0)
      attr_reader :v
      Field(Model::List[self], default: [])
      attr_reader :kids
    end
  end

  def array
    item = model(extra: :forbid) do
      Field(String, pattern: /\A[A-Z0-9-]+\z/)
      attr_reader :sku
      Field(Integer, gt: 0)
      attr_reader :qty
      Field(Float, ge: 0.0)
      attr_reader :price
    end
    model(extra: :forbid) do
      Field(Model::List[item], max_items: 5000)
      attr_reader :items
    end
  end

  TREE = ->(d, v) { { "v" => v, "kids" => d.zero? ? [] : Array.new(3) { TREE.(d - 1, v) } } }
  # profile => [class builder, valid input, invalid input]
  PROFILES = {
    "flat" => [:flat, { "id" => 42, "name" => "Ada Lovelace", "email" => "ada@example.com", "age" => 36, "active" => true },
               { "id" => 0, "name" => "", "email" => "nope", "age" => 200, "active" => "maybe" }],
    "nested" => [:nested, { "name" => "Ada", "address" => { "street" => "1 Main St", "city" => "London", "geo" => { "lat" => 51.5, "lng" => -0.1 } } },
                 { "name" => "Ada", "address" => { "street" => "", "city" => 7, "geo" => { "lat" => 99.0, "lng" => -999.0 } } }],
    "patterns" => [:patterns, { "code" => "ABC-1234", "email" => "ada@example.com" }, { "code" => "abc-12", "email" => "nope" }],
    "recursive" => [:recursive, TREE.(4, 1), TREE.(4, 0)],
    "array 1000" => [:array, { "items" => Array.new(1000) { |i| { "sku" => "SKU-#{i}", "qty" => 1 + (i % 5), "price" => 9.99 } } },
                     { "items" => Array.new(1000) { |i| { "sku" => "bad sku #{i}", "qty" => 0, "price" => 9.99 } } }]
  }.freeze

  def symbolize(value)
    case value
    when Hash then value.to_h { |k, v| [k.to_sym, symbolize(v)] }
    when Array then value.map { |v| symbolize(v) }
    else value
    end
  end

  # Objects allocated per call: GC off, after warmup calls (YJIT compiles during them).
  def allocations(call)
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

  ONLY = ENV["ONLY"] && Regexp.new(ENV["ONLY"])

  def emit(name, call)
    return if ONLY && !ONLY.match?(name)

    allocs = allocations(call)
    entry = Benchmark.ips(quiet: true) do |x|
      x.config(time: TIME, warmup: [TIME / 2, 0.5].min)
      x.report("x", &call)
    end.entries.first
    puts JSON.generate(case: name, ips: entry.ips, error: entry.error_percentage, allocs: allocs)
  end

  # A call that raises ValidationError for invalid input, rescued.
  def rescuing(&call) = -> { call.call rescue Model::ValidationError } # rubocop:disable Style/RescueModifier
end

GateSuite::PROFILES.each do |profile, (builder, valid, invalid)|
  klass = GateSuite.public_send(builder)
  { "valid" => valid, "invalid" => invalid }.each do |validity, input|
    source = JSON.generate(input)
    symbols = GateSuite.symbolize(input)
    expected_ok = validity == "valid"
    abort "#{profile} #{validity}: unexpected outcome" unless klass.validate(input).failure? != expected_ok

    GateSuite.emit("#{profile} #{validity} validate", -> { klass.validate(input) })
    GateSuite.emit("#{profile} #{validity} validate!", GateSuite.rescuing { klass.validate!(input) })
    GateSuite.emit("#{profile} #{validity} validate_json", -> { klass.validate_json(source) })
    GateSuite.emit("#{profile} #{validity} new", GateSuite.rescuing { klass.new(**symbols) })
    if expected_ok
      instance = klass.validate(input)
      GateSuite.emit("#{profile} valid to_h", -> { instance.to_h })
    end
  end
end

# Information only: profiles of types the baseline may not have (`Any`, `Map`). They run only on a
# library that defines the type, so a baseline without it records nothing for them, and gate.rb
# reports them unjudged (B's iterations per second and allocations).
module GateSuite
  module_function

  # A ~1 KB JSON object under an Any field (extra: :forbid: the invalid input adds an undeclared
  # key, so the value is still copied).
  def any_value
    model(extra: :forbid) do
      Field(Model::Any)
      attr_reader :data
    end
  end

  def string_map
    model do
      Field(Model::Map[String, Integer, gt: 0])
      attr_reader :scores
    end
  end

  ANY_DATA = { "user" => { "id" => 42, "name" => "Ada Lovelace", "email" => "ada@example.com", "roles" => %w[admin editor viewer] },
               "settings" => { "theme" => "dark", "locale" => "en-GB", "notifications" => { "email" => true, "sms" => false, "push" => true } },
               "history" => Array.new(12) { |i| { "at" => "2026-10-#{10 + i}T12:00:00Z", "event" => "login", "ip" => "10.0.0.#{i}" } } }.freeze
  SCORES = Array.new(20) { |i| ["subject_#{i}", 1 + i] }.to_h.freeze
  INFO_PROFILES = {
    "info any 1KB" => [:any_value, :Any, { "data" => ANY_DATA }, { "data" => ANY_DATA, "extra" => 1 }],
    "info map 20" => [:string_map, :Map, { "scores" => SCORES }, { "scores" => SCORES.transform_values { 0 } }]
  }.freeze
end

GateSuite::INFO_PROFILES.each do |profile, (builder, needs, valid, invalid)|
  next unless Model.const_defined?(needs, false)

  klass = GateSuite.public_send(builder)
  { "valid" => valid, "invalid" => invalid }.each do |validity, input|
    source = JSON.generate(input)
    abort "#{profile} #{validity}: unexpected outcome" unless klass.validate(input).failure? != (validity == "valid")

    GateSuite.emit("#{profile} #{validity} validate", -> { klass.validate(input) })
    GateSuite.emit("#{profile} #{validity} validate_json", -> { klass.validate_json(source) })
  end
end

# frozen_string_literal: true

# One process per engine, round and JIT: ENGINE=codegen|rules ruby [--yjit] attributes_suite.rb.
# An order with 20 lines, as an application has it, to the Hash a response is made of. Prints one JSON line
# per source and way:
#
# - "copy + validate_to_h":      the application copies it into a Hash with String keys first, by hand
# - "validate_attributes_to_h":  the model reads it
# - "validate_attributes":       the same, to an instance
#
# Run through attributes.rb.
require "bundler/setup"
require "json"
require "benchmark/ips"
require "adornment/model"

ENGINE = ENV.fetch("ENGINE")
TIME = Float(ENV.fetch("TIME", "2"))
WARMUP = Float(ENV.fetch("WARMUP", "1"))
Adornment::Model.default_engine = ENGINE.to_sym

class LineOut
  include Adornment::Model[]

  Field Integer, gt: 0
  attr_reader :id

  Field String, min_length: 1
  attr_reader :sku

  Field Integer, ge: 1
  attr_reader :quantity

  Field Float, ge: 0.0
  attr_reader :price
end

class OrderOut
  include Adornment::Model[]

  Field Integer, gt: 0
  attr_reader :id

  Field String
  attr_reader :customer

  Field Optional[String], default: nil
  attr_reader :note

  Field List[LineOut]
  attr_reader :lines
end

Line = Struct.new(:id, :sku, :quantity, :price)
Order = Struct.new(:id, :customer, :note, :lines)

LINES = Array.new(20) { |i| [i + 1, "SKU-#{i}", 1 + (i % 5), 9.5 + i] }
ROW = Order.new(7, "Ada Lovelace", nil, LINES.map { |values| Line.new(*values) })
SYMBOLS = { id: ROW.id, customer: ROW.customer, note: nil, lines: ROW.lines.map(&:to_h) }.freeze
STRINGS = JSON.parse(JSON.generate(SYMBOLS)).freeze

# Source => [the object, how an application copies it by hand (nil: it can be validated as it is)].
SOURCES = {
  "object" => [ROW, lambda do |row|
    { "id" => row.id, "customer" => row.customer, "note" => row.note,
      "lines" => row.lines.map { |line| { "id" => line.id, "sku" => line.sku, "quantity" => line.quantity, "price" => line.price } } }
  end],
  "Symbol Hash" => [SYMBOLS, lambda do |row|
    { "id" => row[:id], "customer" => row[:customer], "note" => row[:note],
      "lines" => row[:lines].map { |line| { "id" => line[:id], "sku" => line[:sku], "quantity" => line[:quantity], "price" => line[:price] } } }
  end],
  "String Hash" => [STRINGS, nil]
}.freeze

def allocations(call)
  500.times { call.call }
  GC.disable
  before = GC.stat(:total_allocated_objects)
  500.times { call.call }
  (GC.stat(:total_allocated_objects) - before).fdiv(500)
ensure
  GC.enable
end

SOURCES.each do |name, (source, copy)|
  ways = {
    "copy + validate_to_h" => copy ? -> { OrderOut.validate_to_h(copy.call(source)) } : -> { OrderOut.validate_to_h(source) },
    "validate_attributes_to_h" => -> { OrderOut.validate_attributes_to_h(source) },
    "validate_attributes" => -> { OrderOut.validate_attributes(source) }
  }
  ways.each do |way, call|
    abort "#{ENGINE} #{name} #{way}: unexpected result" unless call.call.to_h == SYMBOLS

    report = Benchmark.ips(quiet: true) do |x|
      x.config(time: TIME, warmup: WARMUP)
      x.report(name, &call)
    end
    entry = report.entries.first
    puts JSON.generate(impl: way, case: "#{name}, #{ENGINE}", ips: entry.ips, error: entry.error_percentage, allocs: allocations(call))
  end
end

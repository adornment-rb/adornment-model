# frozen_string_literal: true

# Run by spec/late_use_spec.rb in a process of its own, with YJIT: ruby --yjit late_use.rb <engine>.
#
# The speed of `validate` must not depend on what a class was used for before. Times the same call on classes with
# different histories, and prints a line for each case where the slowest takes more than LIMIT times the fastest.
require "adornment/model"

LIMIT = Float(ENV.fetch("LIMIT", "1.5"))
ENGINE = ARGV.fetch(0).to_sym
Model = Adornment::Model

# @param fields [String] a type on each line, for the fields a, b, c
# @param validated [Boolean] whether the first field has a custom validator
def model(fields, extra: :ignore, validated: false)
  Class.new do
    include Model[mode: :lax, engine: ENGINE, extra: extra]
    def self.same(value) = value
    fields.each_line(chomp: true).zip(%w[a b c]) { |type, name| class_eval("Field(#{type})\nattr_reader :#{name}") }
    class_eval("Validates(:a)\ndef self.checked(value) = value") if validated
  end
end

# A nested class is a new one too, each time.
def leaf = model("String")

SMALL = ["String, min_length: 1\nInteger, gt: 0\nModel::Boolean", { "a" => "x", "b" => 1, "c" => true }].freeze

# Name => the fields (nil: no class, one String), an input the class has seen before (nil: none), the input.
CASES = {
  "a class" => [SMALL.first, nil, SMALL.last],
  "a recursive class" => ["String\nModel::Optional[self], default: nil", nil, { "a" => "x", "b" => { "a" => "y" } }],
  "a refused value" => ["String, min_length: 1\nInteger, gt: 0", { "a" => "x", "b" => 1 }, { "a" => "", "b" => "x" }],
  "text for a number" => ["Integer\nFloat", { "a" => 1, "b" => 1.5 }, { "a" => "1", "b" => "1.5" }],
  "a String" => ["String, default: 'x'", {}, { "a" => "x" }],
  "a String with a validator" => ["String, default: 'x'", {}, { "a" => "x" }, true],
  "a nested class" => ["Model::Optional[leaf]", { "a" => nil }, { "a" => { "a" => "x" } }],
  "a list" => ["Model::List[String]", { "a" => [] }, { "a" => %w[x y] }],
  "a list with nil items" => ["Model::List[Model::Optional[String]]", { "a" => [nil] }, { "a" => ["x", nil] }],
  "a list with a validator" => ["Model::List[String, validate: :same]", { "a" => [] }, { "a" => %w[x y] }],
  "a list of a class" => ["Model::List[leaf]", { "a" => [] }, { "a" => [{ "a" => "x" }] }],
  "a list of maps" => ["Model::List[Model::Map[String, String]]", { "a" => [] }, { "a" => [{ "k" => "x" }] }],
  "a map" => ["Model::Map[String, Integer]", { "a" => {} }, { "a" => { "k" => 1 } }],
  "a map of lists" => ["Model::Map[String, Model::List[String]]", { "a" => {} }, { "a" => { "k" => ["x"] } }],
  "a map with validators" => ["Model::Map[Model::Key[String, validate: :same], String, validate: :same]", { "a" => {} }, { "a" => { "k" => "x" } }],
  "one value" => [nil, nil, "x"]
}.freeze

def build(fields, **options) = fields ? model(fields, **options) : Model::TypeAdapter.new(String)

# What calls `validate`: a new method each time, compiled with another class. (One that has seen many classes calls
# the next one through the interpreter, which hides the case.)
def compiled_caller
  caller = Module.new
  caller.module_eval(<<~RUBY)
    def self.run(target, input, times)
      i = 0
      while i < times
        target.validate(input)
        i += 1
      end
    end
  RUBY
  caller.run(build(SMALL.first), SMALL.last, 1_000)
  caller
end

def time(caller, target, input)
  caller.run(target, input, 2_000)
  Array.new(5) do
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    caller.run(target, input, 3_000)
    Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  end.min
end

# What happens to a class before it is timed: calls by the interpreter (fewer and more than YJIT waits for), or
# calls of a compiled caller with the input the class sees first.
HISTORIES = {
  new: ->(_target, _caller, _before, _input) {},
  few_calls: ->(target, _caller, _before, input) { 10.times { target.validate(input) } },
  many_calls: ->(target, _caller, _before, input) { 100.times { target.validate(input) } },
  other_input: ->(target, caller, before, _input) { caller.run(target, before, 200) if before }
}.freeze

def times(fields, before, input, **options)
  HISTORIES.transform_values do |history|
    target = build(fields, **options)
    caller = compiled_caller
    history.call(target, caller, before, input)
    time(caller, target, input)
  end
end

CASES.each do |name, (fields, before, input, validated)|
  (fields ? %i[ignore forbid] : %i[ignore]).each do |extra|
    # The least of three, for a process that was interrupted while it measured.
    all = Array.new(3) { times(fields, before, input, extra: extra, validated: validated) }
    least = HISTORIES.to_h { |history, _| [history, all.map { |times| times[history] }.min] }
    fastest = least.values.min
    slow = least.select { |_, time| time > fastest * LIMIT }.map { |history, time| format("%.1f times slower after %s", time / fastest, history) }
    puts "#{name} (extra: #{extra}): #{slow.join(', ')}" unless slow.empty?
  end
end

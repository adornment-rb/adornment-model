# frozen_string_literal: true

# A `pattern:` Regexp's `timeout:` bounds every match of untrusted input (ReDoS): the stored copy
# keeps it, and a match past it is the value's `:pattern_timeout` error, never a raise.
module PatternTimeoutHelpers
  # @return [Array(Object, Float)] the block's result and the seconds it took
  def timed(&call)
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    thread = Thread.new(&call)
    thread.report_on_exception = false
    raise "still matching after #{WATCHDOG}s: the Regexp's timeout was not applied" unless thread.join(WATCHDOG)

    [thread.value, Process.clock_gettime(Process::CLOCK_MONOTONIC) - started]
  ensure
    thread&.kill
  end
end

RSpec.describe "Model pattern timeouts" do
  # Catastrophic on "a" * 40 + "!". The backreference keeps Onigmo's match cache off, which makes
  # `/\A(a+)+\z/` linear since Ruby 3.2: such a pattern would never reach the timeout.
  TEST_PATTERN = '\A(a+)+\1?\z'
  TIMEOUT = 0.05
  INPUT = "#{'a' * 40}!".freeze
  # Generous against CI jitter; without the timeout the match runs for hours.
  LIMIT = 0.5
  # How long a call may run before the example fails instead of hanging the suite.
  WATCHDOG = 5

  include PatternTimeoutHelpers

  def regexp(frozen:)
    re = Regexp.new(TEST_PATTERN, timeout: TIMEOUT)
    frozen ? re.freeze : re
  end

  it "uses a pattern that is not linear on this Ruby (else no example below reaches the timeout)" do
    expect(Regexp.linear_time?(Regexp.new(TEST_PATTERN))).to be(false)
  end

  [false, true].each do |frozen|
    context "with a #{frozen ? '' : 'non-'}frozen Regexp" do
      let(:pattern) { regexp(frozen: frozen) }
      let(:klass) do
        # One object for each field: Ruby 4.1 freezes every Regexp, and fields share a frozen one.
        re = -> { frozen ? pattern : regexp(frozen: false) }
        dto("Timed") do
          Field(String, pattern: re.call)
          attr_reader :name
          Field(List[String, pattern: re.call])
          attr_reader :tags
          Field(Integer, gt: 0)
          attr_reader :id
        end
      end

      it "stores the Regexp with its timeout (#{frozen ? 'the declared object itself' : 'a frozen copy'})" do
        stored = Model::Constraints::VALUES.fetch(:pattern).store.call(pattern)
        expect(stored.timeout).to eq(TIMEOUT)
        expect(stored).to be_frozen
        expect(stored).to frozen ? equal(pattern) : eq(pattern)
      end

      it "keeps the timeout in the class's table", :codegen_layout do
        klass.__model_compile!
        stored = klass.const_get(:MODEL_T).grep(Regexp)
        expect(stored).not_to be_empty
        expect(stored.map(&:timeout)).to all(eq(TIMEOUT))
      end

      it "records :pattern_timeout for a scalar field and a list item, and checks the other fields" do
        result, elapsed = timed { klass.validate("name" => INPUT, "tags" => ["a", INPUT], "id" => 0) }
        expect(elapsed).to be < LIMIT
        expect(error_list(result)).to eq([[[:name], :pattern_timeout], [[:tags, 1], :pattern_timeout], [[:id], :greater_than]])
        expect(result.errors.first.message).to eq("String took too long to match pattern '#{pattern.source}'")
        expect(result.errors.first.ctx).to eq(pattern: pattern.source)
      end

      it "records :pattern_timeout from validate_json too" do
        json = JSON.generate("name" => INPUT, "tags" => [INPUT], "id" => 1)
        result, elapsed = timed { klass.validate_json(json) }
        expect(elapsed).to be < LIMIT
        expect(error_list(result)).to eq([[[:name], :pattern_timeout], [[:tags, 0], :pattern_timeout]])
      end

      it "still matches and rejects input that finishes in time" do
        expect(klass.validate("name" => "aaa", "tags" => ["a"], "id" => 1).name).to eq("aaa")
        expect(error_list(klass.validate("name" => "b", "tags" => ["b"], "id" => 1)))
          .to eq([[[:name], :string_pattern_mismatch], [[:tags, 0], :string_pattern_mismatch]])
      end
    end
  end
end

# `pattern_timeout:` bounds the patterns that can backtrack and have no timeout of their own; a
# pattern left with no limit at all (no own timeout, no `pattern_timeout:`, no `Regexp.timeout`)
# warns when its class compiles, at its `Field(...)` line.
RSpec.describe "Model pattern_timeout:" do
  include PatternTimeoutHelpers

  LINEAR = /\A[a-z]+@[a-z]+\z/

  around do |example|
    saved = Regexp.timeout
    Regexp.timeout = nil
    example.run
  ensure
    Regexp.timeout = saved
  end

  def stored_patterns(klass) = klass.const_get(:MODEL_T).grep(Regexp)

  it "uses a pattern that is not linear (else no example below exercises the warning)" do
    expect(Regexp.linear_time?(Regexp.new(TEST_PATTERN))).to be(false)
    expect(Regexp.linear_time?(LINEAR)).to be(true)
  end

  it "warns for a pattern that can backtrack with no timeout, naming the field, the pattern and the Field line" do
    re = Regexp.new(TEST_PATTERN)
    line = __LINE__ + 1
    klass = dto("Unbounded") { Field(String, pattern: re); attr_reader :name }
    expect { klass.__model_compile! }
      .to output(%r{\A#{Regexp.escape(File.expand_path(__FILE__))}:#{line}: warning: Unbounded#name: pattern #{Regexp.escape(re.inspect)} }).to_stderr
  end

  it "warns for a list item's pattern too" do
    re = Regexp.new(TEST_PATTERN)
    line = __LINE__ + 1
    klass = dto("UnboundedItems") { Field(List[String, pattern: re]); attr_reader :tags }
    expect { klass.__model_compile! }.to output(/:#{line}: warning: UnboundedItems#tags \(each item\): pattern /).to_stderr
  end

  it "keeps the Field line through a GC between the declaration and the first compile" do
    re = Regexp.new(TEST_PATTERN)
    # Declared on a thread that ends, so no stale stack slot keeps the String alive (the GC
    # scans stacks conservatively).
    line = __LINE__ + 1
    klass = Thread.new { dto("Collected") { Field(String, pattern: re); attr_reader :name } }.value
    3.times { GC.start(full_mark: true, immediate_sweep: true) }
    expect { klass.__model_compile! }.to output(/:#{line}: warning: Collected#name: /).to_stderr
  end

  it "warns once per declaration, not again for a subclass compiling the inherited field" do
    re = Regexp.new(TEST_PATTERN)
    parent = dto("Parent") { Field(String, pattern: re); attr_reader :name }
    child = Class.new(parent)
    expect { parent.__model_compile! }.to output(/warning: Parent#name/).to_stderr
    expect { child.__model_compile! }.not_to output.to_stderr
  end

  it "does not warn for a linear pattern, and leaves it as declared under pattern_timeout:" do
    klass = dto("Linear", pattern_timeout: 0.1) { Field(String, pattern: LINEAR); attr_reader :email }
    expect { klass.__model_compile! }.not_to output.to_stderr
    expect(stored_patterns(klass)).to contain_exactly(equal(LINEAR))
    expect(LINEAR.timeout).to be_nil
  end

  it "does not warn for a pattern with its own timeout, and keeps that timeout under pattern_timeout:" do
    re = Regexp.new(TEST_PATTERN, timeout: TIMEOUT)
    klass = dto("Own", pattern_timeout: 1) { Field(String, pattern: re); attr_reader :name }
    expect { klass.__model_compile! }.not_to output.to_stderr
    expect(stored_patterns(klass).map(&:timeout)).to eq([TIMEOUT])
  end

  it "does not warn under pattern_timeout:, and the stored copy has the configured timeout" do
    re = Regexp.new(TEST_PATTERN)
    klass = dto("Configured", pattern_timeout: TIMEOUT) do
      Field(String, pattern: re)
      attr_reader :name
      Field(List[String, pattern: re])
      attr_reader :tags
    end
    expect { klass.__model_compile! }.not_to output.to_stderr
    expect(stored_patterns(klass).map(&:timeout)).to eq([TIMEOUT, TIMEOUT])
    expect(re.timeout).to be_nil # the declared Regexp is not changed
    result, elapsed = timed { klass.validate("name" => INPUT, "tags" => [INPUT]) }
    expect(elapsed).to be < LIMIT
    expect(error_list(result)).to eq([[[:name], :pattern_timeout], [[:tags, 0], :pattern_timeout]])
  end

  it "inherits pattern_timeout: like the rest of the configuration" do
    re = Regexp.new(TEST_PATTERN)
    parent = Class.new { include Model[pattern_timeout: TIMEOUT] }
    child = Class.new(parent) { Field(String, pattern: re); attr_reader :name }
    expect { child.__model_compile! }.not_to output.to_stderr
    expect(stored_patterns(child).map(&:timeout)).to eq([TIMEOUT])
  end

  it "does not warn when Regexp.timeout is set by the time the class compiles" do
    re = Regexp.new(TEST_PATTERN)
    klass = dto("Global") { Field(String, pattern: re); attr_reader :name }
    Regexp.timeout = TIMEOUT
    expect { klass.__model_compile! }.not_to output.to_stderr
    expect(stored_patterns(klass).map(&:timeout)).to eq([nil]) # the global applies at match time
  end

  it "takes nil or a positive number of seconds" do
    expect(dto("NilTimeout", pattern_timeout: nil).model_config.pattern_timeout).to be_nil
    expect(dto("IntTimeout", pattern_timeout: 2).model_config.pattern_timeout).to eq(2)
    [0, -1, Float::INFINITY, Float::NAN, "0.1", true].each do |bad|
      expect { Model[pattern_timeout: bad] }.to raise_error(ArgumentError, /pattern_timeout: must be nil or a positive number of seconds/)
    end
  end
end

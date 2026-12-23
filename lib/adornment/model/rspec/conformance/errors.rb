# frozen_string_literal: true

# The error record: `type` (the code), `loc` (the path), `msg`, `input` and `ctx`.
# Types and messages follow the Messages table; `ctx` holds the failed check's values
# from the IR; `input` is the value the check failed on, as the input gave it, read on demand.
# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: error records (type, ctx, input)" do
    def record(result) = result.errors.map(&:to_h)

    describe "types, messages and ctx" do
      let(:lax) do
        dto("ELax") do
          Field(Optional[Integer], default: nil)
          attr_reader :i

          Field(Optional[Float], default: nil)
          attr_reader :f

          Field(Optional[Boolean], default: nil)
          attr_reader :b

          Field(Optional[Symbol], default: nil)
          attr_reader :y

          Field(Optional[String], default: nil)
          attr_reader :s
        end
      end

      it "names a lax type error by what the value was" do
        expect(error_list(lax.validate("i" => "x", "f" => "x", "b" => "x", "y" => "\xFF".b.force_encoding("UTF-8"), "s" => 1)))
          .to eq([[[:i], :int_parsing], [[:f], :float_parsing], [[:b], :bool_parsing], [[:y], :string_unicode], [[:s], :string_type]])
        expect(error_list(lax.validate("i" => 1.5, "f" => [], "b" => [], "y" => 1))).to eq([[[:i], :int_from_float], [[:f], :float_type], [[:b], :bool_type], [[:y], :symbol_type]])
        expect(error_list(lax.validate("i" => Float::NAN))).to eq([[[:i], :finite_number]])
        expect(error_list(lax.validate("i" => []))).to eq([[[:i], :int_type]])
        expect(lax.validate("i" => "x", "i2" => 1).errors.first.message).to eq("Input should be a valid integer, unable to parse string as an integer")
        expect(lax.validate("i" => 1.5).errors.first.message).to eq("Input should be a valid integer, got a number with a fractional part")
      end

      it "gives strict mode the type's own error, whatever the value" do
        strict = dto("EStrict", mode: :strict) { Field(Integer); attr_reader :i; Field(Float); attr_reader :f; Field(Boolean); attr_reader :b }
        expect(error_list(strict.validate("i" => "1", "f" => "1", "b" => "true"))).to eq([[[:i], :int_type], [[:f], :float_type], [[:b], :bool_type]])
        expect(error_list(strict.validate("i" => 1.5, "f" => Float::INFINITY, "b" => true))).to eq([[[:i], :int_type], [[:f], :finite_number]])
      end

      it "gives each constraint its error type, message and ctx" do
        klass = dto("EConstraints") do
          Field(Integer, gt: 0, default: 1)
          attr_reader :a
          Field(Integer, ge: 1, default: 1)
          attr_reader :b
          Field(Float, lt: 1.5, default: 0.0)
          attr_reader :c
          Field(Integer, le: 9, default: 0)
          attr_reader :d
          Field(String, min_length: 2, default: "xx")
          attr_reader :e
          Field(String, max_length: 1, default: "")
          attr_reader :g
          Field(String, pattern: /\A[a-z]+\z/i, default: "a")
          attr_reader :h
          Field(String, in: %w[admin user], default: "user")
          attr_reader :j
          Field(List[Integer], min_items: 1, default: [1])
          attr_reader :k
          Field(Map[String, Integer], max_entries: 1, default: {})
          attr_reader :l
        end
        input = { "a" => 0, "b" => 0, "c" => 2.0, "d" => 10, "e" => "x", "g" => "xy", "h" => "1", "j" => "root", "k" => [], "l" => { "a" => 1, "b" => 2 } }
        expect(record(klass.validate(input)).map { |e| e.except(:input) }).to eq([
          { type: :greater_than, loc: [:a], msg: "Input should be greater than 0", ctx: { gt: 0 } },
          { type: :greater_than_equal, loc: [:b], msg: "Input should be greater than or equal to 1", ctx: { ge: 1 } },
          { type: :less_than, loc: [:c], msg: "Input should be less than 1.5", ctx: { lt: 1.5 } },
          { type: :less_than_equal, loc: [:d], msg: "Input should be less than or equal to 9", ctx: { le: 9 } },
          { type: :string_too_short, loc: [:e], msg: "String should have at least 2 characters", ctx: { min_length: 2 } },
          { type: :string_too_long, loc: [:g], msg: "String should have at most 1 character", ctx: { max_length: 1 } },
          { type: :string_pattern_mismatch, loc: [:h], msg: "String should match pattern '\\A[a-z]+\\z'", ctx: { pattern: "\\A[a-z]+\\z" } },
          { type: :literal_error, loc: [:j], msg: "Input should be 'admin' or 'user'", ctx: { expected: "'admin' or 'user'" } },
          { type: :too_short, loc: [:k], msg: "List should have at least 1 item after validation", ctx: { field_type: "List", min_length: 1 } },
          { type: :too_long, loc: [:l], msg: "Dictionary should have at most 1 item after validation", ctx: { field_type: "Dictionary", max_length: 1 } }
        ])
      end

      it "writes in: as the expected values" do
        three = dto("EIn") { Field(Integer, in: [1, 2, 3]); attr_reader :n; Field(Symbol, in: %i[a]); attr_reader :s; Field(String, in: ["it's", "a\"b", "c"]); attr_reader :t }
        expect(three.validate("n" => 4, "s" => :b, "t" => "x").errors.map(&:ctx)).to eq([{ expected: "1, 2 or 3" }, { expected: ":a" }, { expected: %("it's", "a\\"b" or 'c') }])
      end

      it "names the kinds of values a list, a map and a nested class must be" do
        inner = dto("EInner") { Field(Integer); attr_reader :n }
        klass = dto("EKinds") { Field(List[Integer]); attr_reader :l; Field(Map[String, Integer]); attr_reader :m; Field(inner); attr_reader :o }
        expect(record(klass.validate("l" => {}, "m" => [], "o" => 1))).to eq([
          { type: :list_type, loc: [:l], msg: "Input should be a valid list", input: {} },
          { type: :dict_type, loc: [:m], msg: "Input should be a valid dictionary", input: [] },
          { type: :model_type, loc: [:o], msg: "Input should be a valid dictionary or instance of EInner", input: 1, ctx: { class_name: "EInner" } }
        ])
      end

      it "keeps the key order and leaves out ctx when the check has none" do
        result = dto("EOrder") { Field(Integer, gt: 0); attr_reader :a; Field(Integer); attr_reader :b }.validate("a" => 0)
        expect(result.errors.map { |e| e.to_h.keys }).to eq([%i[type loc msg input ctx], %i[type loc msg input]])
        expect(result.errors.map(&:ctx)).to eq([{ gt: 0 }, nil])
        expect(result.errors.first.ctx).to be_frozen
      end

      it "names the validator and the exception class of a validator_error, and nothing for a custom error" do
        klass = dto("EValidators") do
          Field(Integer)
          attr_reader :a
          Field(Integer)
          attr_reader :b

          Validates(:a)
          def self.boom(_) = raise(ArgumentError, "secret")

          Validates(:b)
          def self.odd(n) = n.odd? ? n : Adornment::Model.error("must be odd", code: :odd)
        end
        expect(record(klass.validate("a" => 1, "b" => "2"))).to eq([
          { type: :validator_error, loc: [:a], msg: "Validator boom raised ArgumentError", input: 1, ctx: { validator: :boom, error: "ArgumentError" } },
          { type: :odd, loc: [:b], msg: "must be odd", input: "2" }
        ])
      end

      it "gives depth_exceeded the class's max_depth" do
        deep = dto("EDeep", max_depth: 2) { Field(Any); attr_reader :v }
        expect(deep.validate("v" => [[[[1]]]]).errors.first.ctx).to eq(max_depth: 2)
      end
    end

    describe "input" do
      let!(:address) { dto("EAddress", extra: :forbid) { Field(String, pattern: /\A\d{5}\z/); attr_reader :zip; Field(Integer, default: 0); attr_reader :n } }
      let(:customer) do
        dto("ECustomer", extra: :forbid) do
          Field(Integer)
          attr_reader :id
          Field(EAddress)
          attr_reader :home
          Field(List[List[Integer]], default: [])
          attr_reader :rows
          Field(Map[Key[String, max_length: 3], Integer], default: {})
          attr_reader :scores
          Field(Float, default: 0.0)
          attr_reader :f
        end
      end

      it "is the value as given, before any coercion" do
        given = "1e400"
        result = customer.validate("id" => 1, "home" => { "zip" => "12345" }, "f" => given)
        expect(error_list(result)).to eq([[[:f], :finite_number]])
        expect(result.errors.first.input).to equal(given)
      end

      it "walks nested objects, lists, map values and keys" do
        home = { "zip" => "x", "n" => "y" }
        row = [1, "z"]
        input = { "id" => 1, "home" => home, "rows" => [[1], row], "scores" => { "long" => 1, "a" => "q" } }
        result = customer.validate(input)
        expect(result.errors.map { |e| [e.path, e.input] }).to eq([
          [[:home, :zip], "x"], [[:home, :n], "y"], [[:rows, 1, 1], "z"], [[:scores, "long", :"[key]"], "long"], [[:scores, "a"], "q"]
        ])
        expect(result.errors[2].input).to equal(row[1])
      end

      it "is the object a missing key is missing from" do
        home = { "n" => 1 }
        input = { "home" => home }
        result = customer.validate(input)
        expect(result.errors.map { |e| [e.path, e.code] }).to eq([[[:id], :missing], [[:home, :zip], :missing]])
        expect(result.errors[0].input).to equal(input)
        expect(result.errors[1].input).to equal(home)
      end

      it "is the input itself for its own model_type, and the value for a nested one" do
        expect(customer.validate([1]).errors.first.input).to eq([1])
        result = customer.validate("id" => 1, "home" => :nope)
        expect(result.errors.first.to_h).to include(type: :model_type, loc: [:home], input: :nope)
      end

      it "reads an undeclared key's own value, a Symbol beside a String field included" do
        result = customer.validate("id" => 1, :id => 2, "home" => { "zip" => "12345", "q" => 3 })
        expect(result.errors.map { |e| [e.path, e.code, e.input] }).to eq([[[:home, "q"], :extra_forbidden, 3], [[:id], :extra_forbidden, 2]])
      end

      it "reads keys: :symbol input and keywords to new" do
        sym = dto("ESym", keys: :symbol) { Field(Integer, gt: 0); attr_reader :n }
        expect(sym.validate(n: 0).errors.first.input).to eq(0)
        expect(sym.validate("n" => 5, n: 0).errors.first.input).to eq(0)
        expect { sym.new(n: -1) }.to raise_error(ValidationError) { |e| expect(e.errors.first.input).to eq(-1) }
      end

      it "reads validate_json's parsed document" do
        result = customer.validate_json(%({"id":"x","home":{"zip":"1"},"rows":[[1,"z"]]}))
        expect(result.errors.map { |e| [e.path, e.input] }).to eq([[[:id], "x"], [[:home, :zip], "1"], [[:rows, 0, 1], "z"]])
        expect(result.input).to eq("id" => "x", "home" => { "zip" => "1" }, "rows" => [[1, "z"]])
      end

      it "keeps the input as given in the Failure, not the copy validation read" do
        sub = Class.new(Hash).new.merge!("id" => "x")
        sub = Class.new(Hash)[sub]
        result = customer.validate(sub)
        expect(result.input).to equal(sub)
      end

      it "reads odd Hashes without calling their methods or their default proc" do
        hostile = Class.new(Hash) do
          %i[[] fetch dig key? each each_pair keys values to_h size].each { |name| define_method(name) { |*| raise "called #{name}" } }
        end
        home = hostile.new
        Hash.instance_method(:store).bind_call(home, "zip", "x")
        input = Hash.new { raise "default proc" }
        input.store("id", "bad")
        input.store("home", home)
        result = customer.validate(input)
        expect(result.errors.map { |e| [e.path, e.input] }).to eq([[[:id], "bad"], [[:home, :zip], "x"]])
      end

      it "reads the pair validation read from an identity Hash with two equal keys" do
        input = {}.compare_by_identity
        input[+"id"] = 1
        input[+"id"] = "late"
        input["home"] = { "zip" => "12345" }
        result = customer.validate(input)
        expect(result.errors.map { |e| [e.path, e.input] }).to eq([[[:id], "late"]])
      end

      it "compares errors with their ctx: two classes' own model_type errors differ" do
        other = dto("EOther") { Field(Integer); attr_reader :n }
        expect(customer.validate(nil).errors.map(&:message)).to eq(other.validate(nil).errors.map(&:message))
        expect(customer.validate(nil)).not_to eq(other.validate(nil))
        expect(customer.validate(nil)).to eq(customer.validate(5))
      end

      it "keeps an error's eql? and hash consistent when ctx values are == but not eql?" do
        whole = Error.new([:n].freeze, :greater_than, "Input should be greater than 1", { gt: 1 }.freeze)
        decimal = Error.new([:n].freeze, :greater_than, "Input should be greater than 1", { gt: 1.0 }.freeze)
        expect(whole).to eq(decimal)
        expect(whole).not_to eql(decimal)
        expect(whole).to eql(Error.new([:n].freeze, :greater_than, "Input should be greater than 1", { gt: 1 }.freeze))
        expect([whole, decimal].uniq.size).to eq(2)
      end

      it "is nil for an error read outside a Failure" do
        expect(Error.of([:a].freeze, :missing).input).to be_nil
      end

      # One step per error, whatever the size of the Hash it is in: walking every pair for each error took
      # 45 s for 20,000 undeclared keys (a 250 KB document). Two sizes are compared, not a time with a
      # limit, so a busy machine does not fail it: eight times the errors took 64 times as long.
      it "reads thousands of errors under one Hash in time that follows their number" do
        keys = ->(count) { (1..count).to_h { |i| ["k#{i}", i] } }
        fastest = lambda do |&errors|
          Array.new(3) do
            fresh = errors.call
            started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            fresh.each(&:to_h)
            Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
          end.min
        end

        undeclared = ->(count) { customer.validate(keys.(count).merge("id" => 1, "home" => { "zip" => "12345" })).errors }
        expect(undeclared.(8_000).map(&:input)).to eq(keys.(8_000).values)
        expect(fastest.call { undeclared.(8_000) }).to be < 24 * fastest.call { undeclared.(1_000) }

        scores = dto("EScores") { Field(Map[String, Integer, gt: 8_000]); attr_reader :scores }
        low = ->(count) { scores.validate("scores" => keys.(count)).errors }
        expect(low.(8_000).map { |e| e.to_h[:input] }).to eq(keys.(8_000).values)
        expect(fastest.call { low.(8_000) }).to be < 24 * fastest.call { low.(1_000) }
      end

      it "reads a key that is a String subclass, a Symbol key and an Integer key of a map" do
        text = Class.new(String)
        keyed = dto("EKeyed") do
          Field(Map[String, Integer], default: {})
          attr_reader :by_text
          Field(Map[Symbol, Integer], default: {})
          attr_reader :by_name
          Field(Map[Integer, Integer], default: {})
          attr_reader :by_number
        end
        result = keyed.validate("by_text" => { text.new("a") => "x" }, "by_name" => { b: "y" }, "by_number" => { (2**70) => "z", 3 => "w" })
        expect(result.errors.map { |e| [e.path, e.input] }).to eq([
          [[:by_text, "a"], "x"], [[:by_name, :b], "y"], [[:by_number, 2**70], "z"], [[:by_number, 3], "w"]
        ])
      end
    end
  end
end

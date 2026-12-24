# frozen_string_literal: true

# `validate` never raises and never returns a wrong result, whatever the input values
# (R1-R3: what a review found on 2026-10-22). The input-value fuzz spec checks the same invariant
# broadly; these are the reported cases.
# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: robustness" do
    describe "R1: a Float field never holds a non-finite value" do
      let(:lax) { dto("LaxFloat") { Field(Optional[Float], default: nil); attr_reader :f; Field(Optional[List[Float]], default: nil); attr_reader :fs } }
      let(:strict) { dto("StrictFloat", mode: :strict) { Field(Float); attr_reader :f } }

      it "reports not_finite for Infinity reached by coercion, as a field and as an item" do
        [10**400, -10**400, "1e400", "-1e400"].each do |huge|
          expect(error_list(lax.validate("f" => huge))).to eq([[[:f], :finite_number]]), huge.to_s[0, 10]
          expect(error_list(lax.validate("fs" => [1.5, huge]))).to eq([[[:fs, 1], :finite_number]])
        end
        expect(lax.validate("f" => "1e400").errors.first.message).to eq("Input should be a finite number")
      end

      it "reports not_finite for Infinity and NaN passed directly, in both modes" do
        [Float::INFINITY, -Float::INFINITY, Float::NAN].each do |value|
          expect(error_list(lax.validate("f" => value))).to eq([[[:f], :finite_number]])
          expect(error_list(strict.validate("f" => value))).to eq([[[:f], :finite_number]])
        end
      end

      it "raises ValidationError, not anything else, from validate!" do
        expect { lax.validate!("f" => 10**400) }.to raise_error(Adornment::Model::ValidationError, /f: Input should be a finite number/)
      end

      it "still converts large finite numbers" do
        expect(lax.validate("f" => 10**20).f).to eq(1.0e20)
        expect(lax.validate("f" => "1e300").f).to eq(1.0e300)
      end
    end

    describe "R2: only keys that are there fill fields" do
      let!(:klass) do
        dto("Present", extra: :forbid) do
          Field(Integer)
          attr_reader :n

          Field(Integer, default: 5)
          attr_reader :d

          Field(Optional[Integer], default: nil)
          attr_reader :o
        end
      end

      it "ignores a Hash's default value" do
        expect(error_list(klass.validate(Hash.new(42)))).to eq([[[:n], :missing]])
        expect(klass.validate(Hash.new(42).update("n" => 1)).to_h).to eq(n: 1, d: 5, o: nil)
      end

      it "ignores a default whose own nil? lies" do
        liar = Object.new
        def liar.nil? = true
        expect(error_list(klass.validate(Hash.new(liar)))).to eq([[[:n], :missing]])
      end

      it "ignores a default proc whose own ! and nil? lie, and never calls it" do
        calls = 0
        liar = proc { |_, _| calls += 1 }
        liar.define_singleton_method(:!) { true }
        liar.define_singleton_method(:nil?) { true }
        expect(error_list(klass.validate(Hash.new(&liar)))).to eq([[[:n], :missing]])
        expect(calls).to eq(0)
      end

      it "never calls a Hash's default proc" do
        input = Hash.new { |_, key| raise "default proc called for #{key.inspect}" }.update("n" => 1)
        expect(klass.validate(input).to_h).to eq(n: 1, d: 5, o: nil)
      end

      it "reads an identity Hash by equal keys" do
        input = {}.compare_by_identity
        input[String.new("n")] = 1
        input[String.new("o")] = 2
        expect(klass.validate(input).to_h).to eq(n: 1, d: 5, o: 2)
      end

      it "reads a Hash subclass through a plain copy, never through its own methods" do
        lying = Class.new(Hash) do
          def [](_) = 99
          def key?(_) = true
          def size = 0
          def default = nil
          def default_proc = nil
          def compare_by_identity? = false
        end
        expect(klass.validate(lying.new.update("n" => 1, "zz" => 2)).then { |r| error_list(r) }).to eq([[["zz"], :extra_forbidden]])
        expect(klass.validate(lying.new.update("n" => 1)).to_h).to eq(n: 1, d: 5, o: nil)
      end

      it "applies to nested objects, list items and symbol keys" do
        outer = dto("Outer") { Field(Present); attr_reader :p; Field(List[Present], default: []); attr_reader :ps }
        expect(error_list(outer.validate("p" => Hash.new(1), "ps" => [Hash.new(1)])))
          .to eq([[[:p, :n], :missing], [[:ps, 0, :n], :missing]])
        symbols = dto("Symbols", keys: :symbol) { Field(Integer); attr_reader :n }
        expect(error_list(symbols.validate(Hash.new(3)))).to eq([[[:n], :missing]])
      end
    end

    describe "R3: text that is not valid UTF-8 is a validation error, never an exception" do
      broken = (+"ab\xFF").force_encoding(Encoding::UTF_8).freeze
      utf16 = "true".encode(Encoding::UTF_16LE).freeze
      latin1 = "caf\u00e9".encode(Encoding::ISO_8859_1).freeze
      odd = [broken, utf16, "7".encode(Encoding::UTF_16LE).freeze, latin1]

      let(:lax) do
        dto("Text") do
          Field(Optional[Integer], default: nil)
          attr_reader :i

          Field(Optional[Float], default: nil)
          attr_reader :f

          Field(Optional[Adornment::Model::Boolean], default: nil)
          attr_reader :b

          Field(Optional[Symbol], default: nil)
          attr_reader :s

          Field(Optional[String], default: nil)
          attr_reader :t

          Field(Optional[String], pattern: /abc/, min_length: 1, in: %w[abc xabc], default: nil)
          attr_reader :p

          Field(Optional[List[String]], default: nil)
          attr_reader :ts
        end
      end

      it "makes every coercer reject non-text with a type error, before any parsing" do
        odd.each do |bad|
          expect(error_list(lax.validate("i" => bad, "f" => bad, "b" => bad, "s" => bad)))
            .to eq([[[:i], :int_parsing], [[:f], :float_parsing], [[:b], :bool_parsing], [[:s], :string_unicode]]), bad.dump
        end
      end

      it "gives String fields and items invalid_encoding before patterns, lengths and in:" do
        odd.each do |bad|
          result = lax.validate("t" => bad, "p" => bad, "ts" => ["ok", bad])
          expect(error_list(result)).to eq([[[:t], :string_unicode], [[:p], :string_unicode], [[:ts, 1], :string_unicode]]), bad.dump
        end
        expect(lax.validate("t" => broken).errors.first.message).to eq("Input should be a valid string, unable to parse raw data as a unicode string")
      end

      it "checks a String subclass's bytes, not what its methods claim" do
        liar = Class.new(String) do
          def ascii_only? = true
          def valid_encoding? = true
        end
        expect(error_list(lax.validate("t" => liar.new(broken), "i" => liar.new(broken)))).to eq([[[:i], :int_parsing], [[:t], :string_unicode]])
      end

      it "accepts ASCII in any ASCII-compatible encoding and valid non-ASCII UTF-8" do
        ascii = (+"abc").force_encoding(Encoding::ASCII_8BIT)
        expect(lax.validate("t" => "caf\u00e9", "p" => "xabc").to_h).to include(t: "caf\u00e9", p: "xabc")
        expect(lax.validate("p" => ascii).p).to eq("abc")
      end

      it "renders undeclared keys that are not text, and keys that are objects, without raising" do
        strict = dto("Keys", extra: :forbid) { Field(Integer); attr_reader :n }
        shy = Object.new
        def shy.hash = raise("hash called")
        def shy.to_s = raise("to_s called")
        input = {}.compare_by_identity # identity: building it calls no key's `hash`
        input.update("n" => 1, utf16 => 1, broken => 2, 7 => 3)
        input[shy] = 4
        result = strict.validate(input)
        expect(result.messages).to eq(["#{utf16.dump}: Extra inputs are not permitted", "#{broken.dump}: Extra inputs are not permitted",
                                       "7: Extra inputs are not permitted", "#<Object>: Extra inputs are not permitted"])
        expect { strict.validate!(input) }.to raise_error(Adornment::Model::ValidationError)
      end

      it "never hashes a non-String, non-Symbol key of a plain Hash again" do
        strict = dto("PlainKeys", extra: :forbid) { Field(Integer); attr_reader :n }
        once = Object.new
        calls = 0
        once.define_singleton_method(:hash) { (calls += 1) == 1 ? 1 : raise("hash called again") }
        input = { "n" => 1 }
        input[once] = 2 # one call, here
        expect(error_list(strict.validate(input))).to eq([[[once], :extra_forbidden]])
        expect(calls).to eq(1)
      end

      it "rejects String defaults and in: members that are not valid UTF-8" do
        expect { dto { Field(String, default: broken) } }.to raise_error(Adornment::Model::DefinitionError, /valid UTF-8/)
        expect { dto { Field(String, in: ["a", latin1]) } }.to raise_error(Adornment::Model::DefinitionError, /in: members/)
      end
    end

    # A hostile text can use up the whole timeout of a Regexp: matched twice, it would take twice as long.
    describe "R4: a text is matched against a pattern once" do
      # @param matched [Array<String>] gets every text the Regexp is asked to match
      def recording(matched, &match)
        re = Regexp.new('\A[a-z]+\z')
        re.define_singleton_method(:match?) { |text| (matched << text) && (match ? match.call : super(text)) }
        re.freeze
      end

      def texts(re)
        dto("Texts") do
          Field(String, min_length: 1, pattern: re)
          attr_reader :field

          Field(List[String, pattern: re])
          attr_reader :items

          Field(Map[Key[String, pattern: re], Integer])
          attr_reader :keys

          Field(Map[String, String, pattern: re])
          attr_reader :values
        end
      end

      good = { "field" => "a", "items" => %w[b c], "keys" => { "d" => 1 }, "values" => { "x" => "e" } }
      bad = { "field" => "A", "items" => %w[B c D], "keys" => { "E" => 1 }, "values" => { "x" => "F" } }

      it "whether it matches or not, wherever the pattern is" do
        klass = texts(recording(matched = []))
        [:validate, :validate_to_h, ->(input) { klass.validate_json(JSON.generate(input)) }].each do |call|
          call = klass.method(call) if call.is_a?(Symbol)
          expect(call.(good)).not_to be_a(Adornment::Model::Failure)
          expect(matched).to eq(%w[a b c d e])
          matched.clear
          expect(error_list(call.(bad)).map(&:last).uniq).to eq([:string_pattern_mismatch])
          expect(matched).to eq(%w[A B c D E F])
          matched.clear
        end
      end

      it "when the match takes too long" do
        klass = texts(recording(matched = []) { raise Regexp::TimeoutError })
        expect(error_list(klass.validate(bad)).map(&:last).uniq).to eq([:pattern_timeout])
        expect(matched).to eq(%w[A B c D E F])
      end

      it "in a TypeAdapter" do
        adapter = Adornment::Model::TypeAdapter[String, pattern: recording(matched = [])]
        expect(adapter.validate("a")).to eq("a")
        expect(adapter.validate("A")).to be_a(Adornment::Model::Failure)
        expect(matched).to eq(%w[a A])
      end
    end
  end
end

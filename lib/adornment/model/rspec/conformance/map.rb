# frozen_string_literal: true

require "json"

# In Adornment::Model lexically, so class bodies written as blocks resolve List, Map, Key, Optional
# and Any.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: maps (Map, Key)" do
    let!(:point) { dto("MapPoint") { Field(Integer); attr_reader :x } }
    let!(:scores) { dto("MapScores") { Field(Map[String, Integer, gt: 0], max_entries: 3); attr_reader :scores } }

    def messages(result) = result.errors.map(&:to_s)

    it "checks every key and value, and stores a frozen plain Hash in input order" do
      stored = scores.validate("scores" => { "math" => 5, "art" => "7" }).scores
      expect(stored).to eq("math" => 5, "art" => 7)
      expect([stored.frozen?, stored.keys]).to eq([true, %w[math art]])
      expect(error_list(scores.validate("scores" => { "math" => 0, "art" => "x" }))).to eq([[[:scores, "math"], :greater_than], [[:scores, "art"], :int_parsing]])
      expect(messages(scores.validate("scores" => { "math" => 0 }))).to eq(["scores.math: Input should be greater than 0"])
    end

    it "checks the map itself first: an object, then its entry counts" do
      sized = dto("MapSized") { Field(Map[String, Integer], min_entries: 1, max_entries: 2); attr_reader :m }
      expect(error_list(sized.validate("m" => [1]))).to eq([[[:m], :dict_type]])
      expect(sized.validate("m" => [1]).errors.first.message).to eq("Input should be a valid dictionary")
      expect(error_list(sized.validate("m" => {}))).to eq([[[:m], :too_short]])
      expect(error_list(sized.validate("m" => { "a" => "x", "b" => 1, "c" => 2 }))).to eq([[[:m], :too_long]])
    end

    it "keeps the caller's frozen plain Hash when nothing changes, copies it otherwise" do
      frozen = { "a" => 1 }.freeze
      expect(scores.validate("scores" => frozen).scores).to equal(frozen)
      coerced = { "a" => "1" }.freeze
      expect(scores.validate("scores" => coerced).scores).not_to equal(coerced)
      mutable = { "a" => 1 }
      expect(scores.validate("scores" => mutable).scores).not_to equal(mutable)
      expect(mutable).not_to be_frozen
    end

    describe "keys" do
      it "puts key errors after the key as given, with the [key] marker, before the value's" do
        keyed = dto("MapKeyed") { Field(Map[Key[String, pattern: /\A[a-z]+\z/], Integer]); attr_reader :m }
        result = keyed.validate("m" => { "ok" => 1, "Bad Key" => "x" })
        expect(error_list(result)).to eq([[[:m, "Bad Key", :"[key]"], :string_pattern_mismatch], [[:m, "Bad Key"], :int_parsing]])
        expect(messages(result).first).to eq("m.Bad Key.[key]: String should match pattern '\\A[a-z]+\\z'")
      end

      it "coerces keys in lax mode and rejects other key types in strict mode" do
        by_id = dto("MapById") { Field(Map[Integer, String]); attr_reader :m }
        strict = dto("MapStrict", mode: :strict) { Field(Map[String, Integer]); attr_reader :m; Field(Map[Integer, Integer], default: {}); attr_reader :n }
        expect(by_id.validate("m" => { "1" => "a", 2.0 => "b" }).m).to eq(1 => "a", 2 => "b")
        expect(scores.validate("scores" => { sym: 1 }).scores).to eq("sym" => 1)
        expect(error_list(strict.validate("m" => { sym: 1 }))).to eq([[[:m, :sym, :"[key]"], :string_type]])
        expect(error_list(strict.validate("m" => {}, "n" => { "1" => 1 }))).to eq([[[:n, "1", :"[key]"], :int_type]])
      end

      it "converts JSON keys to the key type in both modes, symbol keys included" do
        %i[lax strict].each do |mode|
          json = dto("MapJson", mode: mode, keys: :symbol) { Field(Map[String, Integer]); attr_reader :m; Field(Map[Integer, Integer], default: {}); attr_reader :n }
          result = json.validate_json('{"m": {"a": 1}, "n": {"7": 1}}')
          expect([mode, result.m, result.n]).to eq([mode, { "a" => 1 }, { 7 => 1 }])
        end
      end

      it "reports a key that is the same as an earlier one after conversion, at the second" do
        by_id = dto("MapDuplicates") { Field(Map[Integer, Integer]); attr_reader :m }
        expect(error_list(by_id.validate("m" => { "1" => 1, 1 => 2 }))).to eq([[[:m, 1, :"[key]"], :duplicate_key]])
        expect(messages(scores.validate("scores" => { a: 1, "a" => 2 }))).to eq(["scores.a.[key]: Key is the same as an earlier key after conversion"])
        identity = {}.compare_by_identity
        identity[+"k"] = 1
        identity[+"k"] = 2
        expect(error_list(scores.validate("scores" => identity))).to eq([[[:scores, "k", :"[key]"], :duplicate_key]])
      end

      it "rejects key objects that are not String, Symbol or Integer without calling them" do
        key = Object.new
        input = { key => 1 }
        key.define_singleton_method(:hash) { raise "hash" }
        expect(error_list(scores.validate("scores" => input))).to eq([[[:scores, key, :"[key]"], :string_type]])
        expect(messages(scores.validate("scores" => { nil => 1 }))).to eq(["scores.#<NilClass>.[key]: Input should be a valid string"])
      end
    end

    describe "values" do
      it "takes model values, nested errors under the key" do
        by_name = dto("MapPoints") { Field(Map[String, MapPoint]); attr_reader :m }
        expect(by_name.validate("m" => { "a" => { "x" => 1 } }).m["a"].x).to eq(1)
        expect(error_list(by_name.validate("m" => { "a" => { "x" => "no" } }))).to eq([[[:m, "a", :x], :int_parsing]])
      end

      it "nests maps and lists both ways" do
        nested = dto("MapNested") do
          Field(Map[String, List[Integer, gt: 0], max_items: 2]); attr_reader :lists
          Field(List[Map[String, Integer], max_entries: 1], default: []); attr_reader :maps
          Field(Map[String, Map[Symbol, Integer]], default: {}); attr_reader :deep
        end
        expect(nested.validate("lists" => { "a" => [1, 2] }, "deep" => { "x" => { "y" => 1 } }).deep).to eq("x" => { y: 1 })
        result = nested.validate("lists" => { "a" => [1, 0], "b" => [1, 1, 1] }, "maps" => [{ "k" => 1 }, { "k" => 1, "l" => 2 }], "deep" => { "x" => { "y" => "z" } })
        expect(error_list(result)).to eq([[[:lists, "a", 1], :greater_than], [[:lists, "b"], :too_long], [[:maps, 1], :too_long], [[:deep, "x", "y"], :int_parsing]])
      end

      it "takes Optional at each level: the map, its values" do
        optional = dto("MapOptional") { Field(Optional[Map[String, Optional[Integer]]], default: nil); attr_reader :m }
        expect(optional.validate({}).m).to be_nil
        expect(optional.validate("m" => nil).m).to be_nil
        expect(optional.validate("m" => { "a" => nil, "b" => 1 }).m).to eq("a" => nil, "b" => 1)
        expect(error_list(scores.validate("scores" => { "a" => nil }))).to eq([[[:scores, "a"], :int_type]])
      end

      it "takes Any values, stored deeply frozen" do
        attributes = dto("MapAny") { Field(Map[String, Any]); attr_reader :m }
        stored = attributes.validate("m" => { "a" => [+"x", { "b" => nil }], "c" => nil }).m
        expect(stored).to eq("a" => ["x", { "b" => nil }], "c" => nil)
        expect(Ractor.shareable?(stored)).to be(true)
      end
    end

    describe "validators" do
      it "runs key and value validators per entry, values only on a clean entry and never on nil (Any aside)" do
        calls = []
        klass = dto("MapValidated") do
          Field(Map[Key[String, validate: :key], Optional[Integer], validate: :value]); attr_reader :m
          Field(Map[String, Any, validate: :any], default: {}); attr_reader :any
          define_singleton_method(:key) { |k| (calls << [:key, k]) && (k == "bad" ? Adornment::Model.error("no", code: :bad) : k.upcase) }
          define_singleton_method(:value) { |v| (calls << [:value, v]) && v + 1 }
          define_singleton_method(:any) { |v| (calls << [:any, v]) && v }
        end
        result = klass.validate("m" => { "a" => 1, "bad" => 2, "n" => nil, "t" => "x" }, "any" => { "z" => nil })
        expect(calls).to eq([[:key, "a"], [:value, 1], [:key, "bad"], [:key, "n"], [:key, "t"], [:any, nil]])
        expect(error_list(result)).to eq([[[:m, "bad", :"[key]"], :bad], [[:m, "t"], :int_parsing]])
        expect(klass.validate("m" => { "a" => 1 }).m).to eq("A" => 2)
      end

      it "gives Validates the whole map, only when it is clean" do
        seen = []
        klass = dto("MapFieldValidated") do
          Field(Map[String, Integer]); attr_reader :m
          Validates(:m)
          define_singleton_method(:whole) { |m| (seen << m) && m }
        end
        klass.validate("m" => { "a" => "x" })
        klass.validate("m" => { "a" => "1" })
        expect(seen).to eq([{ "a" => 1 }])
        expect(seen.first).to be_frozen
      end
    end

    it "dumps model values by their declared class in to_h, in a new Hash" do
      sub = Class.new(point) { Field(Integer, default: 0); attr_reader :y }
      by_name = dto("MapDump") { Field(Map[String, MapPoint]); attr_reader :m; Field(Map[String, Integer], default: {}); attr_reader :s }
      instance = by_name.validate!("m" => { "a" => sub.validate!("x" => 1, "y" => 2) }, "s" => { "k" => 1 }.freeze)
      expect(instance.to_h).to eq(m: { "a" => { x: 1 } }, s: { "k" => 1 })
      expect(instance.to_h[:s]).not_to equal(instance.s)
    end

    it "takes a literal default, checked and frozen, and a factory's result copied" do
      klass = dto("MapDefaults") do
        Field(Map[String, Integer], default: { "a" => 1 }); attr_reader :literal
        Field(Map[String, Integer], default: -> { { "b" => 2 } }); attr_reader :factory
      end
      expect(klass.validate({}).to_h).to eq(literal: { "a" => 1 }, factory: { "b" => 2 })
      expect([klass.validate({}).literal.frozen?, klass.validate({}).factory.frozen?]).to eq([true, true])
    end

    describe "hostile input" do
      it "never runs a Hash subclass's own methods, a default proc, or a key's hash" do
        hostile = Class.new(Hash) { def each = raise("each"); def each_pair = raise("each_pair"); def size = raise("size"); def [](*) = raise("[]"); def keys = raise("keys") }
        input = hostile.new.merge!("a" => 1)
        expect(scores.validate("scores" => input).scores).to eq("a" => 1)
        defaulted = Hash.new { raise "default proc" }.merge!("b" => 2)
        expect(scores.validate("scores" => defaulted).scores).to eq("b" => 2)
        expect(scores.validate("scores" => defaulted).scores.default_proc).to be_nil
      end

      it "fails deep or cyclic values inside a map without a stack overflow" do
        any_map = dto("MapDeep") { Field(Map[String, Any]); attr_reader :m }
        deep = (1..20_000).reduce(1) { |inner, _| [inner] }
        expect(error_list(any_map.validate("m" => { "d" => deep }))).to eq([[[:m, "d"], :depth_exceeded]])
        cycle = {}
        cycle["self"] = cycle
        nested = dto("MapCycle") { Field(Map[String, Map[String, Integer]]); attr_reader :m }
        expect(error_list(nested.validate("m" => cycle))).to eq([[[:m, "self", "self"], :int_type]])
      end
    end

    describe "declaration errors" do
      def declared(&) = expect { dto("MapDeclared", &) }
      def at_field(text) = /map\.rb:\d+: #{Regexp.escape(text)}/

      it "rejects a Map without both types, with three, or a Key outside its position" do
        declared { Field(Map[]) }.to raise_error(DefinitionError, at_field("Map needs a key type and a value type: Map[String, Integer]"))
        declared { Field(Map[String]) }.to raise_error(DefinitionError, at_field("Map needs a key type and a value type: Map[String, Integer]"))
        declared { Field(Map[String, Integer, Float]) }.to raise_error(DefinitionError, at_field("Map takes a key type and a value type, got String, Integer, Float"))
        declared { Field(Key[String]) }.to raise_error(DefinitionError, at_field("Key[String] goes only in Map's key position: Map[Key[String], ...]"))
        declared { Field(List[Key[String]]) }.to raise_error(DefinitionError, at_field("Key[String] goes only in Map's key position: Map[Key[String], ...]"))
      end

      it "rejects other key types and nil keys" do
        declared { Field(Map[Float, Integer]) }.to raise_error(DefinitionError, at_field("Map keys must be String, Symbol or Integer, got Float"))
        declared { Field(Map[Key[Optional[String]], Integer]) }.to raise_error(DefinitionError, at_field("Map keys are never nil: Key[Optional[String]] cannot take Optional[...]"))
        declared { Field(Map[String, Optional[Any]]) }.to raise_error(DefinitionError, at_field("Optional[Any] is redundant: Any already accepts nil"))
      end

      it "names the right level for a misplaced constraint" do
        declared { Field(Map[String, Integer], gt: 0) }.to raise_error(DefinitionError, at_field("gt: applies to the values, not the map; did you mean Map[String, Integer, gt: 0]?"))
        declared { Field(Map[String, Integer, max_entries: 3]) }.to raise_error(DefinitionError, at_field("max_entries: applies to Map, not Integer"))
        declared { Field(Map[String, Integer, min_length: 1]) }.to raise_error(DefinitionError, at_field("min_length: is not a constraint of Integer fields"))
      end

      it "points Hash[...] at Map, and a shadowing Map at Adornment::Model::Map" do
        declared { Field(Hash[String, Integer]) }.to raise_error(DefinitionError, at_field("#{{ String => Integer }.inspect} is not a type: write a map as Map[K, V] (Hash[...] builds a Hash)"))
        shadow = stub_const("MapShop::Map", Module.new)
        declared { Field(shadow) }.to raise_error(DefinitionError, at_field("MapShop::Map is not Adornment::Model::Map; write Adornment::Model::Map[...]"))
      end

      it "checks literal defaults at every level" do
        declared { Field(Map[String, Integer, gt: 0], default: { "a" => 0 }) }.to raise_error(DefinitionError, at_field("default: 0 does not meet gt: 0"))
        declared { Field(Map[String, Integer], default: { a: 1 }) }.to raise_error(DefinitionError, at_field("default: must be a string (String), got :a"))
        declared { Field(Map[String, Integer], default: [1]) }.to raise_error(DefinitionError, at_field("default: must be a Hash, got [1]"))
      end
    end

    it "describes maps in the IR" do
      klass = dto("MapIR") { Field(Map[Key[String, pattern: /a/], List[Integer], validate: :v], max_entries: 2); attr_reader :m; define_singleton_method(:v) { _1 } }
      type = klass.schema[:fields].first[:type]
      expect([type[:kind], type[:constraints], type[:key][:kind], type[:key][:constraints].keys, type[:value][:kind], type[:value][:validators]])
        .to eq([:map, { max_entries: 2 }, :string, [:pattern], :list, [:v]])
      expect(klass.schema[:features]).to include(:maps, :map_key_constraints, :item_validators)
    end

    # A BasicObject has no `nil?`; only a Hash that compares by identity can hold one as a key.
    it "reports a key that is a BasicObject without calling it" do
      key = BasicObject.new
      given = {}.compare_by_identity
      given[key] = "x"
      [String, Symbol, Integer].each_with_index do |type, i|
        klass = dto("MapOfBasic#{i}") { Field(Map[type, Integer]); attr_reader :m }
        result = klass.validate("m" => given)
        expect(result).to be_failure
        expect(result.errors.map { |e| [e.path.size, e.path[1].equal?(key), e.code] }).to include([3, true, Messages::TYPE_CODES.fetch(IR.build(klass, warn: false)[:fields][0][:type][:key][:kind])])
        expect(result.messages.first).to start_with("m.#<BasicObject>.[key]: ")
      end
    end
  end
end

# frozen_string_literal: true

require "json"
require "set"

# In Adornment::Model lexically, so class bodies written as blocks resolve List, Optional and Any.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: any values (Any)" do
    # Any: every value passes, nil included; stored as a deeply frozen copy (Frozen.copy).
    let!(:any) { dto("AnyBox") { Field(Any); attr_reader :v } }
    let!(:point) { dto("AnyPoint") { Field(Integer); attr_reader :x } }

    def deep_frozen?(value) = Ractor.shareable?(value)

    it "passes every JSON value unchanged, and reads JSON null as nil" do
      [nil, true, false, 0, -7, 1.5, "", "text", [], [1, "a", nil], {}, { "k" => { "l" => [true] } }].each do |value|
        expect(any.validate_json(JSON.generate("v" => value)).v).to eq(value)
        expect(any.validate("v" => value).v).to eq(value)
      end
    end

    it "coerces nothing, in either mode" do
      strict = dto("AnyStrict", mode: :strict) { Field(Any); attr_reader :v }
      expect([any.validate("v" => "42").v, strict.validate("v" => "42").v, any.validate("v" => :sym).v]).to eq(["42", "42", :sym])
    end

    it "keeps the presence rules: required without a default, omittable with one" do
      omittable = dto("AnyOmittable") { Field(Any, default: nil); attr_reader :v; Field(Any, default: { "a" => [1] }); attr_reader :w }
      expect(error_list(any.validate({}))).to eq([[[:v], :missing]])
      expect(any.validate("v" => nil).v).to be_nil
      expect(omittable.validate({}).to_h).to eq(v: nil, w: { "a" => [1] })
      expect(omittable.validate({}).w).to be_frozen
    end

    it "stores a deeply frozen copy and leaves the caller's objects alone" do
      input = { "h" => { "s" => +"text", "a" => [+"x", [1]] }, "set" => Set[+"e"] }
      stored = any.validate("v" => input).v
      expect(stored).to eq(input)
      expect(deep_frozen?(stored)).to be(true)
      expect([input.frozen?, input["h"].frozen?, input["h"]["s"].frozen?, input["h"]["a"].frozen?]).to eq([false, false, false, false])
    end

    it "keeps a value that is already deeply frozen, the very object" do
      frozen = { "a" => ["x".freeze].freeze }.freeze
      text = "y".freeze
      expect(any.validate("v" => frozen).v).to equal(frozen)
      expect(any.validate("v" => text).v).to equal(text)
    end

    it "turns mutable subclasses into their plain base class, keeps frozen ones as they are" do
      hash_class = Class.new(Hash)
      string_class = Class.new(String)
      array_class = Class.new(Array)
      mutable = hash_class.new.merge!("a" => array_class.new([string_class.new("s")]))
      mutable.default = 0
      stored = any.validate("v" => mutable).v
      expect([stored.class, stored["a"].class, stored["a"][0].class, stored.default]).to eq([Hash, Array, String, nil])
      frozen = string_class.new("t").freeze
      expect(any.validate("v" => frozen).v).to equal(frozen)
    end

    it "keeps other objects by reference, not frozen" do
      callable = proc {}
      object = Object.new
      stored = any.validate("v" => [callable, object]).v
      expect([stored[0], stored[1], stored.frozen?, object.frozen?]).to eq([callable, object, true, false])
    end

    it "fails only a value nested deeper than max_depth, at the field's path" do
      nested = ->(levels) { (1..levels).reduce(1) { |inner, _| [inner] } }
      shallow = dto("AnyShallow", max_depth: 3) { Field(Any); attr_reader :v; Field(List[Any], default: []); attr_reader :l }
      expect(shallow.validate("v" => nested.(3)).v).to eq(nested.(3))
      expect(error_list(shallow.validate("v" => nested.(4)))).to eq([[[:v], :depth_exceeded]])
      expect(error_list(shallow.validate("v" => 1, "l" => [1, nested.(4)]))).to eq([[[:l, 1], :depth_exceeded]])
      expect(shallow.validate("v" => nested.(4)).errors.first.message).to eq("Input is nested deeper than 3 levels")
      expect(error_list(any.validate_json(JSON.generate("v" => nested.(65))))).to eq([[[:v], :depth_exceeded]])
    end

    it "takes Any items, nil included, and keeps a frozen list whose items are all deeply frozen" do
      list = dto("AnyList") { Field(List[Any], max_items: 3); attr_reader :items }
      frozen = [1, "a".freeze, nil].freeze
      expect(list.validate("items" => frozen).items).to equal(frozen)
      copied = list.validate("items" => [+"m", { "k" => [] }]).items
      expect(copied).to eq(["m", { "k" => [] }]).and(satisfy { |items| deep_frozen?(items) })
      expect(error_list(list.validate("items" => [1, 2, 3, 4]))).to eq([[[:items], :too_long]])
    end

    it "gives Validates a given nil but never a default, and validate: every item, nil included" do
      calls = []
      klass = dto("AnyValidated") do
        Field(Any, default: 7); attr_reader :v
        Field(List[Any, validate: :item], default: []); attr_reader :items
        Validates(:v)
        define_singleton_method(:field) { |value| (calls << [:field, value]) && value }
        define_singleton_method(:item) { |value| (calls << [:item, value]) && value }
      end
      klass.validate({})
      expect(calls).to eq([])
      klass.validate("v" => nil, "items" => [nil, { "a" => 1 }])
      expect(calls).to eq([[:field, nil], [:item, nil], [:item, { "a" => 1 }]])
    end

    it "deep-freezes a default factory's result by the same rule" do
      factory = dto("AnyFactory") { Field(Any, default: -> { Class.new(Hash).new.merge!("a" => [+"x"]) }); attr_reader :v }
      stored = factory.validate({}).v
      expect([stored.class, deep_frozen?(stored)]).to eq([Hash, true])
    end

    describe "to_h" do
      it "dumps model instances inside the value by their own class, at any depth, and keeps the rest as stored" do
        sub = Class.new(point) { Field(Integer, default: 0); attr_reader :y }
        plain = { "k" => [1] }
        stored = any.validate!("v" => { "p" => point.validate!("x" => 1), "list" => [sub.validate!("x" => 2, "y" => 3), plain] }).v
        dumped = any.validate!("v" => stored).to_h[:v]
        expect(dumped).to eq("p" => { x: 1 }, "list" => [{ x: 2, y: 3 }, { "k" => [1] }])
        expect(dumped["list"][1]).to equal(stored["list"][1])
        kept = any.validate!("v" => plain)
        expect(kept.to_h[:v]).to equal(kept.v)
      end

      it "dumps instances in Any items and keeps a cycle as stored where it closes" do
        list = dto("AnyDumpList") { Field(List[List[Any]]); attr_reader :rows }
        expect(list.validate!("rows" => [[point.validate!("x" => 5), nil]]).to_h).to eq(rows: [[{ x: 5 }, nil]])
        cycle = [point.validate!("x" => 1)]
        cycle << cycle
        stored = any.validate!("v" => cycle).v
        dumped = any.validate!("v" => stored).to_h[:v]
        expect([dumped[0], dumped[1]]).to eq([{ x: 1 }, stored])
      end

      it "keeps a cycle as stored where it closes in to_wire, and refuses it in to_json" do
        cycle = { "p" => point.validate!("x" => 1) }
        cycle["self"] = [cycle]
        instance = any.validate!("v" => cycle)
        written = instance.to_wire["v"]
        expect(written["p"]).to eq("x" => 1)
        expect(written["self"][0]).to equal(instance.v)
        expect([written.frozen?, written["self"].frozen?]).to eq([false, false])
        expect { instance.to_json }.to raise_error(JSON::NestingError)
      end

      it "copies the containers of an Any in to_wire, also those with no instance inside" do
        plain = any.validate!("v" => { "k" => [1] })
        expect(plain.to_wire).to eq("v" => { "k" => [1] })
        expect([plain.to_wire["v"].frozen?, plain.to_wire["v"]["k"].frozen?]).to eq([false, false])
      end
    end

    describe "hostile values" do
      it "never calls a method of the value, and never raises" do
        string = Class.new(String) { def dup = raise("dup"); def to_s = raise("to_s"); def frozen? = true }.new("s")
        array = Class.new(Array) { def each = raise("each"); def size = raise("size"); def [](*) = raise("[]"); def to_a = raise("to_a") }.new([1, [2]])
        hash = Class.new(Hash) { def each_pair = raise("each_pair"); def to_hash = raise("to_hash") }.new.merge!("a" => [1])
        key = Object.new
        keyed = { key => [1] }
        key.define_singleton_method(:hash) { raise "hash" }
        stored = any.validate("v" => [string, array, hash, keyed]).v
        expect([stored[0], stored[1], stored[2]]).to eq(["s", [1, [2]], { "a" => [1] }])
        expect([stored[0].class, stored[1].class, stored[2].class, stored[3].keys.first]).to eq([String, Array, Hash, key])
      end

      it "keeps identity comparison, a Set it cannot hash again, and objects inside a list" do
        identity = {}.compare_by_identity
        identity[+"k"] = 1
        identity[+"k"] = 2
        stored = any.validate("v" => identity).v
        expect([stored.compare_by_identity?, stored.size, stored.frozen?]).to eq([true, 2, true])
        element = Object.new
        set = Set[element]
        element.define_singleton_method(:hash) { raise "hash" }
        expect(any.validate("v" => set).v).to equal(set)
        callable = proc {}
        list = dto("AnyObjects") { Field(List[Any]); attr_reader :items }
        expect(list.validate("items" => [callable]).items.first).to equal(callable)
      end

      it "copies a cycle once and fails nesting far past max_depth without a stack overflow" do
        cycle = [1]
        cycle << cycle
        stored = any.validate("v" => cycle).v
        expect([stored.frozen?, stored[1]]).to eq([true, stored])
        deep = (1..20_000).reduce(1) { |inner, _| [inner] }
        expect(error_list(any.validate("v" => deep))).to eq([[[:v], :depth_exceeded]])
      end
    end

    describe "declaration errors" do
      def declared(&) = expect { dto("AnyDeclared", &) }
      def at_field(text) = /any\.rb:\d+: #{Regexp.escape(text)}/

      it "rejects Optional[Any] at any level" do
        declared { Field(Optional[Any]) }.to raise_error(DefinitionError, at_field("Optional[Any] is redundant: Any already accepts nil"))
        declared { Field(List[Optional[Any]]) }.to raise_error(DefinitionError, at_field("Optional[Any] is redundant: Any already accepts nil"))
      end

      it "rejects constraints on Any, and keeps an enclosing list's" do
        declared { Field(Any, min_length: 1) }.to raise_error(DefinitionError, at_field("Any has no constraints, got min_length:"))
        declared { Field(List[Any, gt: 0]) }.to raise_error(DefinitionError, at_field("Any has no constraints, got gt:"))
        expect(dto("AnyBounded") { Field(List[Any], max_items: 1); attr_reader :l }.validate("l" => [1, 2]).errors.map(&:code)).to eq([:too_long])
      end

      it "points a shadowing Any at Adornment::Model::Any" do
        shadow = stub_const("AnyShop::Any", Module.new)
        declared { Field(shadow) }.to raise_error(DefinitionError, at_field("AnyShop::Any is not Adornment::Model::Any; for any value, write Adornment::Model::Any (AnyShop::Any shadows Any in this namespace)"))
        declared { Field(Object.new) }.to raise_error(DefinitionError, /or Adornment::Model::Any \(a constant of that name in this namespace shadows it\)/)
      end
    end

    it "describes Any on the type nodes" do
      klass = dto("AnyIR") { Field(Any); attr_reader :v; Field(List[Any], default: []); attr_reader :l }
      field, list = klass.schema[:fields]
      expect(field[:type]).to eq(kind: :any, nullable: true, constraints: {}, shown: {}, validators: [])
      expect(list[:type][:item][:kind]).to eq(:any)
      expect(klass.schema[:features]).to include(:any)
    end

    it "copies Hashes nested max_depth: 256 deep within a Fiber's stack" do
      deepest = dto("AnyDeepest", max_depth: 256) { Field(Any); attr_reader :v }
      nested = ->(levels) { (1...levels).reduce({ "k" => 1 }) { |inner, _| { "k" => inner } } }
      outcome = Fiber.new { [deepest.validate("v" => nested.(256)).class, deepest.validate("v" => nested.(257)).errors.first.code] }.resume
      expect(outcome).to eq([deepest, :depth_exceeded])
    end

    it "stores an Error given as a value, in a list and a map too: it is no failure of the item" do
      error = Error.of([:a].freeze, :missing)
      klass = dto("AnyOfErrors") do
        Field(Any); attr_reader :v
        Field(List[Any], default: []); attr_reader :l
        Field(Map[String, Any], default: {}); attr_reader :m
        Field(List[Any, validate: :seen], default: []); attr_reader :checked
        define_singleton_method(:seen) { |value| value.equal?(error) ? :seen : value }
      end
      result = klass.validate("v" => error, "l" => [1, error], "m" => { "k" => error }, "checked" => [error])
      expect(result).to be_a(klass)
      expect([result.v, result.l.last, result.m["k"]]).to all(equal(error))
      expect(result.checked).to eq([:seen])
    end

    # A deeply frozen value is kept, so nothing copies it level by level, and Ruby's own test for one
    # (`Ractor.shareable?`) walks it to the end.
    it "refuses frozen values nested deeper than max_depth too, however deep, and keeps the others" do
      frozen = dto("AnyFrozen") { Field(Any); attr_reader :v }
      wraps = {
        list: ->(inner) { [inner].freeze }, map: ->(inner) { { "k" => inner }.freeze },
        key: ->(inner) { {}.compare_by_identity.tap { |map| map[inner] = 1 }.freeze },
        set: ->(inner) { Set.new.compare_by_identity.add(inner).freeze }
      }
      wraps.each do |name, wrap|
        nested = ->(levels) { levels.times.reduce(1) { |inner, _| wrap.(inner) } }
        expect(frozen.validate("v" => deepest = nested.(64)).v).to equal(deepest), name.to_s
        [65, 20_000].each do |levels|
          value = nested.(levels)
          [value, [value]].each do |given|
            errors = Fiber.new { error_list(frozen.validate("v" => given)) }.resume
            expect(errors).to eq([[[:v], :depth_exceeded]]), "#{name}, #{levels}"
          end
        end
      end
    end

    it "takes a frozen part once, wherever it is: twice in each of 60 levels, in itself, in a list" do
      frozen = dto("AnyShared") { Field(Any); attr_reader :v }
      doubled = 60.times.reduce(["x"].freeze) { |inner, _| [inner, inner].freeze }
      expect(frozen.validate("v" => doubled).v).to equal(doubled)
      expect(frozen.validate("v" => [doubled, doubled]).v).to all(equal(doubled))
      circle = [1].tap { |list| list << list }.freeze
      expect(frozen.validate("v" => circle).v).to equal(circle)
    end
  end
end

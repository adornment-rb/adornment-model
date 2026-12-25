# frozen_string_literal: true

require "json"

# `validate_json(source)`: JSON.parse, then a generated variant of the validator that trusts what
# JSON.parse returns (plain Hashes, Arrays and Strings) and skips the per-object entry guard and
# the subclass copies. Its result must be validate(JSON.parse(source))'s.
# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: validate_json" do
    let!(:geo) do
      dto("JGeo", extra: :forbid) do
        Field(Float, ge: -90.0, le: 90.0)
        attr_reader :lat
      end
    end

    let!(:place) do
      dto("JPlace", extra: :forbid) do
        Field(String, min_length: 1)
        attr_reader :name

        Field(JGeo)
        attr_reader :geo

        Field(List[String], max_items: 3, default: [])
        attr_reader :tags

        Field(Optional[List[JGeo]], default: nil)
        attr_reader :more

        Field(Optional[Integer], gt: 0, default: nil)
        attr_reader :n
      end
    end

    let(:valid) { %({"name":"Ada","geo":{"lat":51.5},"tags":["a","b"],"more":[{"lat":1}],"n":"7"}) }

    it "returns what validate returns for the parsed document" do
      result = place.validate_json(valid)
      expect(result).to be_an_instance_of(place)
      expect(result).to eq(place.validate(JSON.parse(valid)))
      expect(result.tags).to be_frozen
      expect(result.name).to be_frozen
      invalid = %({"name":"","geo":{"lat":95,"x":1},"tags":["a","b","c","d"],"more":[{"lat":"x"}],"y":1})
      expect(error_list(place.validate_json(invalid))).to eq(error_list(place.validate(JSON.parse(invalid))))
      expect(error_list(place.validate_json(invalid)).map(&:last)).to eq(%i[string_too_short less_than_equal extra_forbidden too_long float_parsing extra_forbidden])
    end

    it "reads symbol keys for a keys: :symbol class" do
      sym = dto("JSym", keys: :symbol) { Field(Integer); attr_reader :a }
      expect(sym.validate_json(%({"a":1})).a).to eq(1)
      expect(sym.validate_json(%({"a":1}))).to eq(sym.validate(a: 1))
    end

    it "reports a document that is not JSON as json_invalid, with the parser's message, and the source as its input" do
      ["", "{", "{'a':1}", "[1,]", "NaN", %({"name":"a"} x), "\xFF"].each do |source|
        result = place.validate_json(source)
        expect(error_list(result)).to eq([[[], :json_invalid]])
        expect(result.messages).to eq(["(input): Invalid JSON"])
        error = result.errors.first
        expect(error.input).to equal(source)
        expect(error.ctx.keys).to eq([:error])
        expect(error.ctx[:error]).to be_a(String).and be_frozen
      end
      source = Class.new(String).new("{")
      expect(place.validate_json(source).errors.first.input).to equal(source)
    end

    it "reports a source that is not a String as json_type, the source as its input" do
      [nil, 1, :sym, ["{}"], BasicObject.new].each do |source|
        result = place.validate_json(source)
        expect(error_list(result)).to eq([[[], :json_type]])
        expect(result.messages).to eq(["(input): JSON input should be a string"])
        expect(result.errors.first.input).to equal(source)
        expect(result.errors.first.ctx).to be_nil
      end
    end

    it "reports a document that is JSON but not an object as the input's type error" do
      %w[1 "x" [] null true].each do |source|
        expect(error_list(place.validate_json(source))).to eq([[[], :model_type]])
      end
    end

    it "reads a String subclass as a plain String, calling none of its methods" do
      liar = Class.new(String) do
        %i[to_str to_s encode encode! encoding force_encoding valid_encoding? dup b bytesize unpack1 freeze].each do |name|
          define_method(name) { |*| raise "#{name} called" }
        end
      end
      expect(place.validate_json(liar.new(valid))).to eq(place.validate_json(valid))
      expect(place.validate_json(liar.new(valid.encode(Encoding::ISO_8859_1)))).to eq(place.validate_json(valid))
    end

    it "reports documents nested deeper than JSON.parse allows as invalid_json" do
      deep = ("[" * 101) + ("]" * 101)
      expect(error_list(place.validate_json(%({"name":#{deep}})))).to eq([[[], :json_invalid]])
    end

    it "reports a document with a duplicate key as invalid_json, at any depth and in both key styles" do
      symbols = dto("JDuplicateSymbols", keys: :symbol) { Field(String); attr_reader :name }
      [place, symbols].each do |klass|
        expect(error_list(klass.validate_json('{"name":"a","name":"b"}'))).to eq([[[], :json_invalid]])
        expect(error_list(klass.validate_json('{"name":"a","x":{"k":1,"k":2}}'))).to eq([[[], :json_invalid]])
      end
      expect { place.validate_json!('{"name":"a","name":"b"}') }.to raise_error(ValidationError)
    end

    it "keeps max_depth for recursive classes" do
      tree = dto("JTree", max_depth: 3) { Field(Integer); attr_reader :v; Field(List[JTree], default: []); attr_reader :kids }
      doc = ->(depth) { depth.zero? ? %({"v":0}) : %({"v":#{depth},"kids":[#{doc.call(depth - 1)}]}) }
      expect(tree.validate_json(doc.call(3))).to be_an_instance_of(tree)
      expect(error_list(tree.validate_json(doc.call(4)))).to eq(error_list(tree.validate(JSON.parse(doc.call(4)))))
      expect(error_list(tree.validate_json(doc.call(4))).last.last).to eq(:depth_exceeded)
    end

    it "reports Infinity from a huge number as not_finite" do
      expect(error_list(geo.validate_json(%({"lat":1e400})))).to eq([[[:lat], :finite_number]])
      expect(error_list(geo.validate_json(%({"lat":-1e400})))).to eq([[[:lat], :finite_number]])
    end

    # JSON.parse returns Strings that are not valid UTF-8 (json 2.7, 2.9, 3.1): the trusted variant
    # keeps the text check.
    describe "text JSON.parse lets through" do
      let!(:named) { dto("JNamed", extra: :forbid) { Field(String); attr_reader :name } }

      def utf8(text) = (+text).force_encoding(Encoding::UTF_8)

      it "reports broken bytes in a value as invalid_encoding" do
        [utf8(%({"name":"\xFF"})), utf8(%({"name":"ab\xC3"})), utf8(%({"name":"\xED\xA0\x80"})),
         (+%({"name":"\xFF"})).force_encoding(Encoding::BINARY)].each do |source|
          expect(error_list(named.validate_json(source))).to eq([[[:name], :string_unicode]])
        end
      end

      it "reports a lone surrogate escape as invalid_json or invalid_encoding, as JSON.parse decides" do
        ['{"name":"\ud800"}', '{"name":"\udc00"}'].each do |source|
          expect(error_list(named.validate_json(source)).first.last).to eq(:json_invalid).or eq(:string_unicode)
        end
      end

      it "reports and renders an undeclared key with broken bytes" do
        result = named.validate_json(utf8(%({"name":"a","\xFF":1})))
        expect(error_list(result)).to eq([[["\xFF".b.force_encoding(Encoding::UTF_8)], :extra_forbidden]])
        expect(result.messages).to eq(['"\\xFF": Extra inputs are not permitted'])
      end

      it "reads sources in other encodings as JSON.parse does, never raising" do
        ["{\"name\":\"é\"}".encode(Encoding::UTF_16LE), "{\"name\":\"é\"}".encode(Encoding::ISO_8859_1)].each do |source|
          expect(named.validate_json(source).name).to eq("é")
        end
        high = (+%({"name":"\xE9"})).force_encoding(Encoding::US_ASCII)
        expect(error_list(named.validate_json(high)).first.last).to eq(:json_invalid).or eq(:string_unicode)
      end
    end

    it "raises ValidationError from validate_json!" do
      expect { place.validate_json!("{") }.to raise_error(Adornment::Model::ValidationError, /\(input\): Invalid JSON/)
      expect(place.validate_json!(valid)).to be_an_instance_of(place)
    end

    # As for a Time or a Date ("times and dates"): JSON has no Symbols, and one kind of number.
    it "reads whole numbers for a Float and text for a Symbol in strict mode, and converts nothing else" do
      strict = dto("JStrict", mode: :strict) do
        Field(Float, gt: 0); attr_reader :price
        Field(Symbol, in: %i[open done]); attr_reader :state
        Field(Map[String, List[Float]], default: {}); attr_reader :rates
        Field(Integer, default: 0); attr_reader :count
      end
      result = strict.validate_json('{"price":1,"state":"open","rates":{"a":[1,2.5]}}')
      expect(result.to_h).to eql(price: 1.0, state: :open, rates: { "a" => [1.0, 2.5] }, count: 0)
      expect(strict.cased(:camel).validate_json('{"price":1,"state":"open"}')).to eq(strict.new(price: 1.0, state: :open))
      expect(error_list(strict.validate("price" => 1, "state" => "open"))).to eq([[[:price], :float_type], [[:state], :symbol_type]])

      { '"1.5"' => :float_type, "true" => :float_type, "null" => :float_type, "0" => :greater_than, "1#{'0' * 400}" => :finite_number }.each do |price, code|
        expect([price, error_list(strict.validate_json(%({"price":#{price},"state":"open"})))]).to eq([price, [[[:price], code]]])
      end
      { '"other"' => :literal_error, "1" => :symbol_type, "\"\xFF\"" => :string_unicode }.each do |state, code|
        source = (+%({"price":1,"state":#{state}})).force_encoding(Encoding::UTF_8)
        expect([state, error_list(strict.validate_json(source))]).to eq([state, [[[:state], code]]])
      end
      expect(error_list(strict.validate_json('{"price":1,"state":"open","count":1.0}'))).to eq([[[:count], :int_type]])
    end
  end
end

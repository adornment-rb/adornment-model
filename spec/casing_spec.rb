# frozen_string_literal: true

# Key casing outside the engines: word splitting, TypeAdapter, JSON Schema, and an engine that
# compiles no casings. What every engine must do is the conformance topic "key casing (cased)".
RSpec.describe Adornment::Model::Casing do
  it "splits words at separators and case changes, digits joined to the word before them" do
    expect(%i[snake camel pascal kebab].map { |casing| described_class.convert("home_office_2", casing) })
      .to eq(%w[home_office_2 homeOffice2 HomeOffice2 home-office-2])
    expect(%w[homeOffice HomeOffice home-office HTTPServer line1 line_1].map { |name| described_class.convert(name, :snake) })
      .to eq(%w[home_office home_office home_office http_server line1 line_1])
    expect(described_class.convert("__", :camel)).to eq("__")
    expect { described_class.convert("a", :upper) }.to raise_error(ArgumentError, /unknown casing :upper/)
  end

  it "names what is wrong with a casing" do
    expect(described_class.problem(:camel)).to be_nil
    expect(described_class.problem("camel")).to eq('must be one of :declared, :snake, :camel, :pascal, :kebab, got "camel"')
  end

  describe Adornment::Model::TypeAdapter do
    let!(:point) { dto("CasingPoint") { Field(Integer); attr_reader :x_value } }

    it "reads and writes the model classes inside the type in its casing, never its own value key" do
      adapter = described_class[List[point], casing: :pascal]
      expect(adapter.validate([{ "XValue" => "1" }])).to eq([point.new(x_value: 1)])
      expect(adapter.casing).to eq(:pascal)
      failure = adapter.validate([{ "XValue" => "a" }])
      expect(failure.errors.map { |e| [e.path, e.code, e.input] }).to eq([[[0, :XValue], :int_parsing, "a"]])
      expect(adapter.json_schema).to eq("type" => "array", "items" => { "$ref" => "#/$defs/CasingPoint" },
                                        "$defs" => { "CasingPoint" => { "type" => "object", "title" => "CasingPoint",
                                                                        "properties" => { "XValue" => { "type" => "integer", "title" => "X Value" } },
                                                                        "required" => ["XValue"] } })
    end

    it "gives the same type in another casing, sharing its node" do
      declared = described_class[point]
      kebab = declared.with_casing(:kebab)
      expect(kebab.node).to equal(declared.node)
      expect([kebab.casing, declared.with_casing(:declared)]).to eq([:kebab, declared])
      expect(kebab.validate("x-value" => 2)).to eq(point.new(x_value: 2))
      expect(declared.validate("x-value" => 2)).to be_a(Model::Failure)
      expect { declared.with_casing(:upper) }.to raise_error(ArgumentError, /casing must be one of/)
      expect { described_class[Integer, casing: :upper] }.to raise_error(ArgumentError, /casing must be one of/)
    end
  end

  it "documents a class in a casing (JSON Schema generator casing:)" do
    flags = dto("CasingFlags") do
      Field(Map[Key[String, in: %w[dark_mode]], Integer]); attr_reader :feature_flags
      Field(Map[String, Integer]); attr_reader :by_label
      Field(Map[Key[String, pattern: /\A[a-z_]+\z/], Integer]); attr_reader :by_pattern
      Field(Integer, key: "ID"); attr_reader :id
    end
    schema = flags.cased(:kebab).json_schema
    expect(schema["properties"].keys).to eq(%w[feature-flags by-label by-pattern ID])
    expect(schema["properties"].values.first(3).map { |each| each["propertyNames"] })
      .to eq([{ "type" => "string", "enum" => ["dark-mode"] }, { "type" => "string", "pattern" => described_class::PATTERNS.fetch(:kebab) },
              { "type" => "string", "pattern" => "^[a-z_]+$" }])
    expect(Model::JSONSchema::Generator.new(casing: :declared).object(flags, :input)["properties"].keys).to eq(%w[feature_flags by_label by_pattern ID])
    expect { Model::JSONSchema::Generator.new(casing: :upper) }.to raise_error(ArgumentError, /casing must be one of/)
  end

  it "refuses a casing on a class whose engine compiles none" do
    klass = dto("CasingNoEngine") { Field(Integer); attr_reader :a_b }
    klass.__model_compile!
    engine = Module.new
    allow(Model::Engine).to receive(:fetch).and_call_original
    allow(Model::Engine).to receive(:fetch).with(Model::Engine.resolve(klass)).and_return(engine)
    expect { klass.cased(:camel) }.to raise_error(Model::Engine::Unsupported, /does not support casings, used by CasingNoEngine/)
  end

  it "converts names on its fast paths as the general split does" do
    general = lambda do |name, casing|
      words = Model::Casing.words(name)
      next name.to_s if words.empty?

      { snake: words.join("_"), kebab: words.join("-"), camel: words.first + words.drop(1).map(&:capitalize).join,
        pascal: words.map(&:capitalize).join }.fetch(casing)
    end
    random = Random.new(20_261_221)
    alphabet = [*"a".."c", *"A".."C", "0", "1", "_", "-"]
    names = %w[home_office homeOffice HomeOffice home-office line_1 line1 lineOne a A aB Ab HTTPServer userID x_1_y
               a__b _a a_ - 1abc abc1Def] +
            Array.new(5000) { Array.new(random.rand(1..8)) { alphabet.sample(random: random) }.join }
    names.each do |name|
      Model::Casing::RENAMING.each do |casing|
        expect(Model::Casing.convert(name, casing)).to eq(general.(name, casing)), "#{name.inspect} in #{casing}"
        expect(Model::Casing.convert(name.to_sym, casing)).to eq(general.(name, casing)) unless name.empty?
      end
    end
  end

  it "keeps the map keys it converts up to a bound, and short keys only" do
    cache = Model::Casing.const_get(:KEY_CACHE).fetch(:kebab)
    limit = Model::Casing.const_get(:KEY_CACHE_SIZE)
    cache.clear
    long = "#{'x_' * 40}y"
    expect(Model::Casing.write_key(long, :kebab)).to eq("#{'x-' * 40}y")
    expect(cache).to be_empty
    expect(Model::Casing.write_key(:k_1, :kebab)).to eq("k-1")
    expect(cache).to eq(k_1: "k-1")
    sizes = Array.new(limit + 10) do |i|
      expect(Model::Casing.write_key("k_#{i}", :kebab)).to eq("k-#{i}")
      cache.size
    end
    expect(sizes.max).to eq(limit)
    expect(cache.values).to all(be_frozen)
    expect(Model::Casing.write_key("k_#{limit + 5}", :kebab)).to eq("k-#{limit + 5}")
  ensure
    cache&.clear
  end

  # A cache that stopped at its bound was filled for good by one request with made-up keys: every
  # cased map after it was read 4.6 times slower (7.9 times with YJIT).
  it "keeps the keys that come after the cache was filled: a full cache starts again" do
    cache = Model::Casing.const_get(:KEY_CACHE).fetch(:snake)
    limit = Model::Casing.const_get(:KEY_CACHE_SIZE)
    cache.clear
    (limit + 500).times { |i| Model::Casing.read_key("madeUp#{i}") }
    expect(cache.size).to be <= limit
    expect(Model::Casing.read_key("orderLine")).to eq("order_line")
    expect(cache).to include("orderLine" => "order_line")
    expect(Model::Casing.read_key("orderLine")).to equal(cache.fetch("orderLine"))
  ensure
    cache&.clear
  end

  it "looks a String subclass up as a plain copy: its own eql? and hash never run" do
    cache = Model::Casing.const_get(:KEY_CACHE).fetch(:snake)
    cache.clear
    expect(Model::Casing.read_key("someKey")).to eq("some_key")
    liar = Class.new(String) do
      def eql?(*) = raise("eql? called")
      def ==(*) = raise("== called")
      def hash = raise("hash called")
    end
    expect(Model::Casing.read_key(liar.new("someKey"))).to eq("some_key")
    expect(Model::Casing.read_key(liar.new("otherKey"))).to eq("other_key")
    expect(cache.keys).to all(be_an_instance_of(String))
  ensure
    cache&.clear
  end

  it "writes a key without words to convert as it is, and keeps none in the cache" do
    cache = Model::Casing.const_get(:KEY_CACHE).fetch(:pascal)
    cache.clear
    wide = "aB".encode("UTF-16LE")
    ["", "\xFFb", wide, "".encode("UTF-16LE")].each { |key| expect(Model::Casing.write_key(key, :pascal)).to equal(key) }
    expect(Model::Casing.write_key(wide.to_sym, :pascal)).to eq(wide)
    expect(cache).to be_empty
    expect(Model::Casing.write_key("éA_b", :pascal)).to eq("ÉaB")
  end

  it "compiles a casing's one-pass dump up front when asked (compile_wire!)" do
    klass = dto("CasingEager") { Field(Integer); attr_reader :a_b }
    variant = klass.cased(:kebab)
    expect(variant.compile_wire!).to equal(variant)
    expect(Model::Engines::Codegen::Compiler.generated(klass).key?(:wire_kebab)).to be(Model::Engine.resolve(klass) == :codegen)
    expect(variant.validate_to_wire("a_b" => 1)).to eq("a-b" => 1)
    expect(klass.cased(:declared).compile_wire!.validate_to_wire("a_b" => 1)).to eq("a_b" => 1)
  end

  it "compiles a casing once, and a class's dump of it on first use" do
    klass = dto("CasingOnce") { Field(Integer); attr_reader :a_b }
    variant = klass.cased(:camel)
    expect(klass.cased(:camel)).to equal(variant)
    expect(variant.inspect).to eq("#<Adornment::Model::Casing::Variant CasingOnce camel>")
    if Model::Engine.resolve(klass) == :codegen
      expect(Model::Engines::Codegen::Compiler.generated(klass).keys).to eq(%i[str casing_camel])
      expect(variant.validate_to_wire("a_b" => 1)).to eq("aB" => 1)
      expect(Model::Engines::Codegen::Compiler.generated(klass)[:wire_camel]).to include('"aB" => v0')
    end
  end

  it "compiles under the compilation's lock, so that two first uses cannot wait for each other" do
    expect(Model::Casing.const_get(:LOCK)).to equal(Model::Compilation::LOCK)
  end

  it "documents a default as a request sends it: names in the casing, a field's own key:" do
    money = dto("CasingMoney") do
      Field(Integer); attr_reader :amount_cents
      Field(String, key: "cur"); attr_reader :currency
    end
    price = money.new(amount_cents: 5, currency: "EUR")
    shop = dto("CasingShop") do
      Field(CasingMoney, default: price); attr_reader :min_total
      Field(List[CasingMoney], default: [price]); attr_reader :coin_values
      Field(AnyOf[CasingMoney, Integer], default: price); attr_reader :one_of_two
      Field(Map[String, Integer], default: { "main_site" => 1 }); attr_reader :site_ids
      Field(Any, default: { "as_is" => 1 }); attr_reader :free_form
      Field(Optional[CasingMoney], default: nil); attr_reader :no_total
    end
    defaults = ->(schema) { schema["properties"].transform_values { |property| property.fetch("default") } }
    expect(defaults.(shop.cased(:camel).json_schema))
      .to eq("minTotal" => { "amountCents" => 5, "cur" => "EUR" }, "coinValues" => [{ "amountCents" => 5, "cur" => "EUR" }],
             "oneOfTwo" => { "amountCents" => 5, "cur" => "EUR" }, "siteIds" => { "mainSite" => 1 }, "freeForm" => { "as_is" => 1 }, "noTotal" => nil)
    expect(defaults.(shop.json_schema)["min_total"]).to eq("amount_cents" => 5, "cur" => "EUR")
    Model::Casing::STYLES.each do |casing|
      cased = shop.cased(casing)
      expect(cased.validate(defaults.(cased.json_schema))).to eq(cased.validate({})), casing.inspect
    end
  end

  it "documents a default for a class no casing was compiled for, and none that a casing cannot write" do
    inner = dto("CasingInner") { Field(Integer); attr_reader :a_b }
    default = inner.new(a_b: 1)
    outer = dto("CasingOuter") do
      Field(CasingInner, default: default); attr_reader :first_one
      Field(Map[String, Integer], default: { "a_b" => 1, "aB" => 2 }); attr_reader :same_keys
    end
    properties = Model::JSONSchema::Generator.new(casing: :pascal).object(outer, :input)["properties"]
    expect(properties["FirstOne"]["default"]).to eq("AB" => 1)
    expect(properties["SameKeys"]).not_to have_key("default")
    expect(outer.json_schema["properties"]["same_keys"]["default"]).to eq("a_b" => 1, "aB" => 2)
  end
end

# frozen_string_literal: true

# JSON Schema from the IR: what `validate` accepts (`:input`) and what `to_h` gives (`:output`).
RSpec.describe "JSON Schema" do
  let(:address) do
    dto("Address", extra: :forbid) do
      Field(String, pattern: /\A\d{5}\z/)
      attr_reader :zip
    end
  end

  let(:user) do
    address
    dto("User") do
      Field(Integer, gt: 0, le: 100)
      attr_reader :id

      Field(String, min_length: 1, max_length: 50, in: %w[ada bob])
      attr_reader :name

      Field(Optional[String], default: nil)
      attr_reader :nick

      Field(Optional[Address])
      attr_reader :home

      Field(List[Optional[Integer], ge: 0], max_items: 3, default: [1])
      attr_reader :scores

      Field(Map[Key[String, min_length: 1], Float], max_entries: 2, default: -> { {} })
      attr_reader :weights

      Field(Any, default: nil)
      attr_reader :meta

      Field(Model::Boolean, default: true)
      attr_reader :active

      Field(Symbol)
      attr_reader :role
    end
  end

  it "maps every type and constraint, with titles and literal defaults in input mode" do
    schema = user.json_schema
    expect(schema.slice("$schema", "type", "title", "required")).to eq(
      "$schema" => "https://json-schema.org/draft/2020-12/schema", "type" => "object", "title" => "User",
      "required" => %w[id name home role]
    )
    expect(schema["properties"]).to eq(
      "id" => { "type" => "integer", "exclusiveMinimum" => 0, "maximum" => 100, "title" => "Id" },
      "name" => { "type" => "string", "minLength" => 1, "maxLength" => 50, "enum" => %w[ada bob], "title" => "Name" },
      "nick" => { "type" => %w[string null], "title" => "Nick", "default" => nil },
      "home" => { "anyOf" => [{ "$ref" => "#/$defs/Address" }, { "type" => "null" }], "title" => "Home" },
      "scores" => { "type" => "array", "items" => { "type" => %w[integer null], "minimum" => 0 }, "maxItems" => 3, "title" => "Scores",
                    "default" => [1] },
      "weights" => { "type" => "object", "additionalProperties" => { "type" => "number" }, "propertyNames" => { "type" => "string", "minLength" => 1 },
                     "maxProperties" => 2, "title" => "Weights" },
      "meta" => { "title" => "Meta", "default" => nil },
      "active" => { "type" => "boolean", "title" => "Active", "default" => true },
      "role" => { "type" => "string", "title" => "Role" }
    )
    expect(schema.key?("additionalProperties")).to be(false) # extra: :ignore
    expect(schema["$defs"]).to eq(
      "Address" => { "type" => "object", "title" => "Address", "properties" => { "zip" => { "type" => "string", "pattern" => "^\\d{5}$", "title" => "Zip" } },
                     "required" => ["zip"], "additionalProperties" => false }
    )
  end

  it "requires every field and documents no default in output mode" do
    schema = user.json_schema(mode: :output)
    expect(schema["required"]).to eq(%w[id name nick home scores weights meta active role])
    expect(schema["properties"].values.none? { |property| property.key?("default") }).to be(true)
    expect(schema.dig("$defs", "Address").key?("additionalProperties")).to be(false)
  end

  it "ends recursion with references, to the class itself as #" do
    tree = dto("Tree") do
      Field(String)
      attr_reader :name
    end
    tree.class_eval do
      Field(List[tree], default: [])
      attr_reader :children
    end
    schema = tree.json_schema
    expect(schema.dig("properties", "children", "items")).to eq("$ref" => "#")
    expect(schema.key?("$defs")).to be(false)
  end

  it "places definitions with a custom prefix and namer, once per class and mode" do
    generator = Model::JSONSchema::Generator.new(prefix: "#/components/schemas/", namer: ->(klass, mode) { "#{klass.name}_#{mode}" })
    expect(generator.ref(user, :input)).to eq("$ref" => "#/components/schemas/User_input")
    expect(generator.ref(user, :input)).to eq("$ref" => "#/components/schemas/User_input")
    generator.ref(user, :output)
    expect(generator.definitions.keys).to eq(%w[User_input User_output Address_input Address_output])
    expect { generator.ref(user, :both) }.to raise_error(ArgumentError, /mode: must be :input or :output/)
  end

  it "names anonymous classes Model1, Model2, ..." do
    anonymous = Class.new { include Adornment::Model[] }
    anonymous.Field(Integer)
    anonymous.attr_reader(:n)
    generator = Model::JSONSchema::Generator.new
    expect(generator.ref(anonymous, :input)).to eq("$ref" => "#/$defs/Model1")
    expect(generator.short_name(anonymous)).to eq("Model1")
  end

  it "documents a default only when JSON can hold it, as JSON reads it back" do
    point = dto("Point") do
      Field(Integer)
      attr_reader :x
    end
    holder = dto("Holder") do
      Field(Map[Symbol, Symbol], default: { a: :b })
      attr_reader :tags

      Field(Float, default: 1.5)
      attr_reader :ratio
    end
    expect(holder.json_schema.dig("properties", "tags", "default")).to eq("a" => "b")
    expect(holder.json_schema.dig("properties", "ratio", "default")).to eq(1.5)
    expect(Model::JSONSchema.json_value?(point.new(x: 1))).to be(true)
    expect(Model::JSONSchema.json_value?(Float::NAN)).to be(false)
    cyclic = []
    cyclic << cyclic
    expect(Model::JSONSchema.json_value?(cyclic)).to be(false)
  end

  it "writes a Regexp as an ECMA-262 pattern" do
    word = /[a-z]+/
    { /\A[a-z]+\z/ => "^[a-z]+$", /\Aa\Z/ => "^a$", /\A[\\A]\d\\A/ => "^[\\\\A]\\d\\\\A",
      /\Aab\h+\z/ => "^ab[0-9a-fA-F]+$", /\H[\h:]/ => "[^0-9a-fA-F][0-9a-fA-F:]",
      /\A#{word}(?:-#{word})*\z/ => "^(?:[a-z]+)(?:-(?:[a-z]+))*$",
      /a{,3}b{2}c{1,}?d*?/ => "a{0,3}b{2}c{1,}?d*?", /{{x}}/ => "\\{\\{x\\}\\}",
      /\A[\w.+\-]+\@[^\@\ ]+\.com\z/ => "^[\\w.+\\-]+@[^@ ]+\\.com$",
      /(?<year>\d{4})-(?!00)\k<year>\b/ => "(?<year>\\d{4})-(?!00)\\k<year>\\b",
      /(['"])\p{Lu}\t\x41\u00e9\1/ => "(['\"])\\p{Lu}\\t\\x41\\u00e9\\1",
      # a group that holds a lookaround takes a quantifier; the lookaround itself does not
      /(?:(?=a)a)+(a$|^b)?\b/ => "(?:(?=a)a)+(a$|^b)?\\b", /[\^\]a]^/ => "[\\^\\]a]^" }.each do |regexp, pattern|
      expect(Model::JSONSchema.pattern(regexp)).to eq(pattern), regexp.inspect
    end
  end

  # Ruby warns about `]` first in a class.
  def quiet_regexp(source)
    verbose = $VERBOSE
    $VERBOSE = nil
    Regexp.new(source)
  ensure
    $VERBOSE = verbose
  end

  it "leaves out a pattern ECMA-262 does not have" do
    regexps = [/\Aab\z/i, /a b/x, /a.b/m, /(?i)a/, /(?i:a)/, /#{/a/i}b/, /[[:alpha:]]/, /[a-z&&[^aeiou]]/, /[a[b]]/, /[\H]/, /\p{Greek}/, /\p{^L}/,
               /(?>a)/, /a++/, /a{2}?/, /\R/, /\X/, /a\Kb/, /\Ga/, /\e/, /\u{61}/, /(?<n>a)(?<n>b)/, /(?<n>a)\g<n>/,
               # a quantifier on what matches no character: ECMA-262 refuses it
               "(?=a)*b", "(?!a){2}b", "(?<=a)+b", "(?<!a)?b", "\\b+a", "a\\B*", "^*a", "a$?", "\\A?a", "a\\z*",
               # `]` first in a class is a member in Ruby and closes the class in ECMA-262
               "[^]a]", "[]a]"].map { |regexp| quiet_regexp(regexp) }
    expect(regexps.to_h { |regexp| [regexp, Model::JSONSchema.pattern(regexp)] }.compact).to eq({})

    code = dto("Code") do
      Field(String, min_length: 2, pattern: /\Aab\z/i)
      attr_reader :code

      Field(Map[Key[String, pattern: /\Aab\z/i], Integer], default: {})
      attr_reader :counts
    end
    expect(code.json_schema["properties"])
      .to eq("code" => { "type" => "string", "title" => "Code", "minLength" => 2 },
             "counts" => { "type" => "object", "title" => "Counts", "additionalProperties" => { "type" => "integer" },
                           "propertyNames" => { "type" => "string" }, "default" => {} })
  end

  it "titles a field after its name" do
    expect(Model::JSONSchema.title(:item_id)).to eq("Item Id")
  end

  it "leaves out a default that JSON cannot write: text that is not UTF-8, or more than 100 levels" do
    deep = 120.times.inject(1) { |inner, _| [inner] }
    broken = "caf\xE9"
    holder = dto("Unwritable") do
      Field(Any, default: broken)
      attr_reader :text

      Field(List[Any], default: [{ broken => 1 }])
      attr_reader :name

      Field(Any, default: deep)
      attr_reader :deep

      Field(Any, default: "café")
      attr_reader :fine
    end
    nesting = dto("Nesting") { Field(Unwritable, default: holder.new); attr_reader :inner }
    [holder, holder.cased(:camel)].each do |each|
      expect(each.json_schema["properties"].transform_values { |property| property["default"] }).to eq("text" => nil, "name" => nil, "deep" => nil, "fine" => "café")
      expect(each.json_schema["properties"].select { |_, property| property.key?("default") }.keys).to eq(["fine"])
    end
    expect(nesting.json_schema["properties"]).to eq("inner" => { "$ref" => "#/$defs/Unwritable" })
    expect(holder.new.text).to eq(broken) # still the default
  end
end

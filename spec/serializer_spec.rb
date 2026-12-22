# frozen_string_literal: true

# How the serializer writes a class ({Model::Serializer}). What each output gives is the
# conformance suite's (serialization, names, casing, any).
RSpec.describe "Model::Serializer" do
  let!(:address) { dto("SerAddress") { Field(String, key: "line-one"); attr_reader :line_one } }
  let!(:user) do
    dto("SerUser") do
      Field(String); attr_reader :full_name
      Field(SerAddress); attr_reader :home
      Field(List[SerAddress], default: []); attr_reader :past
      Field(Map[String, Integer], default: {}); attr_reader :counts
    end
  end

  let(:instance) { user.new(full_name: "Ann", home: { line_one: "a" }, past: [{ line_one: "b" }], counts: { "a_b" => 1 }) }

  it "generates one method per output, the same but for the names" do
    ir = user.schema
    sources = { to_h: Model::Serializer::TO_H, wire: Model::Serializer::TO_WIRE[:declared], camel: Model::Serializer::TO_WIRE[:camel] }
              .transform_values { |serializer| serializer.source(user, ir) }
    expect(sources[:to_h]).to eq(<<~RUBY)
      def self.__model_dump(dto)
        d0 = dto.full_name
        d1 = dto.home
        d1 = MODEL_DUMP[1].__model_dump(d1) if MODEL_DUMP[1] === d1
        d2 = dto.past
        d2 = d2.map { |x| MODEL_DUMP[2] === x ? MODEL_DUMP[2].__model_dump(x) : x } if ::Array === d2
        d3 = dto.counts
        d3 = MODEL_DUMP[0].value(MODEL_DUMP[3], d3)
        dto.instance_of?(self) ? { full_name: d0, home: d1, past: d2, counts: d3 } : MODEL_DUMP[0].given({ full_name: d0, home: d1, past: d2, counts: d3 })
      end
    RUBY
    names = '{ full_name: d0, home: d1, past: d2, counts: d3 }'
    expect(sources[:wire]).to eq(sources[:to_h].gsub("__model_dump", "__model_to_wire").gsub("MODEL_DUMP", "MODEL_WIRE")
                                               .gsub(names, '{ "full_name" => d0, "home" => d1, "past" => d2, "counts" => d3 }'))
    expect(sources[:camel]).to eq(sources[:to_h].gsub("__model_dump", "__model_to_wire_camel").gsub("MODEL_DUMP", "MODEL_WIRE_CAMEL")
                                                .gsub(names, '{ "fullName" => d0, "home" => d1, "past" => d2, "counts" => d3 }'))
  end

  it "writes the three outputs" do
    expect(instance.to_h).to eq(full_name: "Ann", home: { line_one: "a" }, past: [{ line_one: "b" }], counts: { "a_b" => 1 })
    expect(instance.to_wire).to eq("full_name" => "Ann", "home" => { "line-one" => "a" }, "past" => [{ "line-one" => "b" }], "counts" => { "a_b" => 1 })
    expect(user.cased(:camel).to_wire(instance))
      .to eq("fullName" => "Ann", "home" => { "line-one" => "a" }, "past" => [{ "line-one" => "b" }], "counts" => { "aB" => 1 })
  end

  it "reserves its table constants" do
    %i[MODEL_DUMP MODEL_WIRE].each do |constant|
      klass = dto("SerClash") { Field(Integer); attr_reader :a }
      klass.const_set(constant, [])
      expect { klass.__model_compile! }
        .to raise_error(Model::DefinitionError, "SerClash defines #{constant}; Model classes reserve constants starting with MODEL_")
    end
  end

  it "leaves out an Any field given Unset, in every wire output" do
    any = dto("SerAny") { Field(Any); attr_reader :note }
    given = any.new(note: Model::Unset)
    expect([given.to_wire, any.cased(:declared).to_wire(given), any.cased(:camel).to_wire(given), given.to_json]).to eq([{}, {}, {}, "{}"])
  end

  # adornment-api 0.1 depends on adornment-model ~> 0.1 and calls these.
  it "answers to the names adornment-api 0.1 calls" do
    counts = user.schema[:fields].last[:type]
    expect(Model::Shared::Wire.dump(user, instance)).to eq(instance.to_wire)
    expect(Model::Shared::Wire.value(counts, { "a_b" => 1 })).to eq("a_b" => 1)
    expect(Model::Casing.dump(counts, { "a_b" => 1 }, :camel)).to eq("aB" => 1)
    expect([Model::Shared::Wire.renames?(user), Model::Shared::Wire.renames?(dto("SerPlain") { Field(Integer); attr_reader :a })]).to eq([true, false])
  end
end

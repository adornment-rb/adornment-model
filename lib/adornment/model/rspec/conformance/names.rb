# frozen_string_literal: true

require "json"

# In Adornment::Model lexically, so class bodies written as blocks resolve the type names.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: names outside Ruby (key:)" do
    let(:hours) { dto("NamedHours") { Field(String, key: "opens-at"); attr_reader :opens_at } }
    let(:office) do
      hours = self.hours
      dto("NamedOffice", extra: :forbid) do
        Field(Integer, gt: 0, key: "daily-capacity"); attr_reader :daily_capacity
        Field(Optional[String], default: nil, key: "services.id"); attr_reader :service_id
        Field(List[hours], default: -> { [] }, key: "working-hours"); attr_reader :working_hours
        Field(Any, default: nil, key: "extra-data"); attr_reader :extra_data
      end
    end
    let(:input) { { "daily-capacity" => "5", "services.id" => "7", "working-hours" => [{ "opens-at" => "09:00" }], "extra-data" => { "a_b" => 1 } } }

    it "reads String keys by their outside names and keeps the Ruby names in to_h" do
      result = office.validate(input)
      expect(result).to have_attributes(daily_capacity: 5, service_id: "7")
      expect(result.to_h).to eq(daily_capacity: 5, service_id: "7", working_hours: [{ opens_at: "09:00" }], extra_data: { "a_b" => 1 })
      expect(office.validate_to_h(input)).to eq(result.to_h)
    end

    it "writes them in to_wire and to_json, at every level" do
      result = office.validate(input)
      expect(result.to_wire).to eq(input.merge("daily-capacity" => 5))
      expect(JSON.parse(result.to_json)).to eq(input.merge("daily-capacity" => 5))
      expect(office.validate_json(result.to_json)).to eq(result)
    end

    it "takes Ruby names in new" do
      expect(office.new(daily_capacity: 1).to_wire).to eq("daily-capacity" => 1, "services.id" => nil, "working-hours" => [], "extra-data" => nil)
    end

    it "names them in error paths, and reads each error's input by them" do
      failure = office.validate("daily-capacity" => 0, "working-hours" => [{ "opens-at" => 4 }], "daily_capacity" => 1)
      expect(error_list(failure)).to eq([[[:"daily-capacity"], :greater_than], [[:"working-hours", 0, :"opens-at"], :string_type], [["daily_capacity"], :extra_forbidden]])
      expect(failure.error_records.map { |record| record[:input] }).to eq([0, 4, 1]) if failure.respond_to?(:error_records)
    end

    it "documents them in JSON Schema" do
      expect(office.json_schema["properties"].keys).to eq(%w[daily-capacity services.id working-hours extra-data])
      expect(office.json_schema["required"]).to eq(["daily-capacity"])
    end

    it "keeps a model written in an Any under its own names" do
      expect(office.new(daily_capacity: 1, extra_data: [hours.new(opens_at: "1")]).to_wire["extra-data"]).to eq([{ "opens-at" => "1" }])
    end

    it "leaves declared names alone without key:" do
      plain = dto("NamedPlain") { Field(Integer); attr_reader :daily_capacity }
      expect(plain.new(daily_capacity: 1).to_wire).to eq("daily_capacity" => 1)
      expect(plain.schema[:fields].first).not_to have_key(:key)
    end

    it "refuses two fields with one outside name, and a key it could not print" do
      clash = dto("NamedClash") do
        Field(Integer, key: "b"); attr_reader :a
        Field(Integer); attr_reader :b
      end
      expect { clash.schema }.to raise_error(DefinitionError, /fields a, b are all written "b"/)
      ["", "a b", "a\"b", "\#{x}", :a, "-a"].each do |key|
        expect { Field.new(Integer, key: key) }.to raise_error(DefinitionError, /key: must be a String/)
      end
    end
  end

  RSpec.shared_examples "adornment-model conformance: fields told apart when not sent (Unset)" do
    let(:klass) do
      dto("UnsetBreak") do
        Field(Optional[String], default: Unset); attr_reader :break_start
        Field(Integer, default: Unset); attr_reader :capacity
      end
    end

    it "answers Unset for a missing key and keeps a given nil" do
      expect(klass.validate({})).to have_attributes(break_start: Unset, capacity: Unset)
      expect(klass.validate("break_start" => nil)).to have_attributes(break_start: nil, capacity: Unset)
      expect(codes(klass.validate("capacity" => nil))).to eq([:capacity] => :int_type)
    end

    it "leaves unset fields out of every dump" do
      result = klass.validate("break_start" => nil)
      expect(result.to_h).to eq(break_start: nil)
      expect(result.to_wire).to eq("break_start" => nil)
      expect(result.to_json).to eq('{"break_start":null}')
      expect(klass.validate_to_h("break_start" => nil)).to eq(break_start: nil)
      expect(klass.validate_to_h({})).to eq({})
    end

    it "documents them as optional, without a default" do
      %i[input output].each do |mode|
        schema = klass.json_schema(mode: mode)
        expect(schema).not_to have_key("required")
        expect(schema["properties"]["capacity"]).not_to have_key("default")
      end
    end

    it "does the same for a field of any type" do
      inner = dto("UnsetInner") { Field(Integer); attr_reader :n }
      types = { any: Any, one_of: AnyOf[Integer, String], flag: Boolean, name: Symbol, at: Time, on: Date, inner: inner,
                ids: List[Integer], tags: List[String], inners: List[inner], grid: List[List[Integer]],
                sizes: Map[String, Integer], notes: Map[String, String], by_name: Map[String, inner] }
      klass = dto("UnsetTypes") { types.each { |name, type| Field(type, default: Unset); attr_reader name } }
      [klass.validate({}), klass.validate_json("{}"), klass.new].each do |result|
        types.each_key { |name| expect(result.public_send(name)).to equal(Unset), name.to_s }
        expect(result.to_h).to eq({})
      end
      expect(klass.validate_to_h({})).to eq({})
      expect(klass.validate("tags" => ["a"], "notes" => { "k" => "v" }).to_h).to eq(tags: ["a"], notes: { "k" => "v" })
    end

    it "leaves out a field that only a subclass may leave unset, when its instance is written by the parent's fields" do
      parent = dto("UnsetParent") do
        Field(Integer)
        attr_reader :a

        Field(Integer, key: "bB", default: 1)
        attr_reader :b
      end
      child = Class.new(parent) { Field(Integer, default: Unset); attr_reader :a }
      holder = dto("UnsetHolder") { Field(parent); attr_reader :one; Field(List[parent]); attr_reader :many }
      unset = child.validate!({})
      held = holder.validate!("one" => unset, "many" => [unset, { "a" => 2 }])
      expect(held.to_h).to eq(one: { b: 1 }, many: [{ b: 1 }, { a: 2, b: 1 }])
      expect(held.to_wire).to eq("one" => { "bB" => 1 }, "many" => [{ "bB" => 1 }, { "a" => 2, "bB" => 1 }])
      expect(JSON.parse(held.to_json)).to eq(held.to_wire)
      expect(holder.validate_to_h("one" => unset, "many" => [])).to eq(one: { b: 1 }, many: [])
    end
  end

  RSpec.shared_examples "adornment-model conformance: one of several types (AnyOf)" do
    let(:operators) { dto("UnionOperators", extra: :forbid) { Field(String); attr_reader :like } }

    it "keeps a value as the type it has, converting nothing" do
      klass = dto("UnionId") { Field(AnyOf[String, Integer]); attr_reader :id }
      ["5", 5].each { |id| expect(klass.validate("id" => id).id).to eql(id) }
      [5.5, true, nil, [], {}].each { |id| expect(codes(klass.validate("id" => id))).to eq([:id] => :union_type) }
    end

    it "stores text frozen, and refuses text that is not valid" do
      klass = dto("UnionText") { Field(AnyOf[Integer, String]); attr_reader :id }
      text = +"abc"
      expect(klass.validate("id" => text).id).to be_frozen
      expect(text).not_to be_frozen
      expect(klass.validate("id" => (+"\xFF").force_encoding(Encoding::UTF_8))).to be_failure
    end

    it "takes nil through Optional, and in: across the types" do
      klass = dto("UnionFlag") { Field(Optional[AnyOf[Boolean, String]], in: [true, false, "true", "false"]); attr_reader :flag }
      [true, "false", nil].each { |flag| expect(klass.validate("flag" => flag).flag).to eql(flag) }
      expect(codes(klass.validate("flag" => "yes"))).to eq([:flag] => :literal_error)
    end

    it "takes nested classes, lists and maps, and dumps them" do
      operators = self.operators
      klass = dto("UnionFilter") do
        Field(AnyOf[String, operators, List[Integer]]); attr_reader :name
        Field(List[AnyOf[String, Integer]]); attr_reader :ids
        Field(Map[String, AnyOf[Integer, operators]]); attr_reader :by_key
      end
      input = { "name" => { "like" => "a" }, "ids" => ["1", 2], "by_key" => { "x" => 1, "y" => { "like" => "b" } } }
      result = klass.validate(input)
      expect(result.name).to be_an_instance_of(operators)
      dumped = { name: { like: "a" }, ids: ["1", 2], by_key: { "x" => 1, "y" => { like: "b" } } }
      expect(result.to_h).to eq(dumped)
      expect(klass.validate_to_h(input)).to eq(dumped)
      expect(result.to_wire).to eq(input)
      expect(klass.validate(input.merge("name" => [1, 2])).name).to eq([1, 2])
      expect(codes(klass.validate(input.merge("name" => { "like" => 1 })))).to eq([:name] => :union_type)
    end

    it "documents plain types as a type list and the others as anyOf" do
      operators = self.operators
      klass = dto("UnionSchema") do
        Field(AnyOf[String, Integer]); attr_reader :id
        Field(AnyOf[String, operators]); attr_reader :name
      end
      properties = klass.json_schema["properties"]
      expect(properties["id"]["type"]).to eq(%w[string integer])
      expect(properties["name"]["anyOf"]).to eq([{ "type" => "string" }, { "$ref" => "#/$defs/UnionOperators" }])
    end

    it "refuses declarations that mean nothing" do
      expect { Field.new(AnyOf[String]) }.to raise_error(DefinitionError, /at least two types/)
      expect { Field.new(AnyOf[String, Optional[Integer]]) }.to raise_error(DefinitionError, /cannot be a member/)
      expect { Field.new(AnyOf[String, Any]) }.to raise_error(DefinitionError, /cannot be a member/)
      expect { Field.new(AnyOf[String, Integer], min_length: 1) }.to raise_error(DefinitionError)
      expect { Field.new(AnyOf[String, Integer, in: [1]]) }.to raise_error(DefinitionError, /goes on the Field/)
    end
  end
end

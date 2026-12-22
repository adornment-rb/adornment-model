# frozen_string_literal: true

# In Adornment::Model lexically, so class bodies written as blocks resolve the type names.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: application objects (validate_attributes)" do
    let!(:address) { dto("AttributeAddress") { Field(String, min_length: 2); attr_reader :city } }
    let(:order) do
      address = self.address
      dto("AttributeOrder", extra: :forbid) do
        Field(Integer, gt: 0); attr_reader :id
        Field(Optional[address], default: nil); attr_reader :home
        Field(List[address], default: -> { [] }); attr_reader :past
        Field(Map[String, address], default: -> { {} }); attr_reader :by_name
        Field(String, default: "new"); attr_reader :state
      end
    end
    # The application's own classes.
    let(:place) { Struct.new(:city) }
    let(:row) { Struct.new(:id, :home, :past, :by_name, :state, :password) }
    let(:record) { row.new("7", place.new("Kyiv"), [place.new("Lviv"), { city: "Odesa" }], { "work" => place.new("Dnipro") }, "paid", "secret") }
    let(:dumped) { { id: 7, home: { city: "Kyiv" }, past: [{ city: "Lviv" }, { city: "Odesa" }], by_name: { "work" => { city: "Dnipro" } }, state: "paid" } }

    # An object with readers for the given names only.
    def reader(**values)
      Class.new { values.each { |name, value| define_method(name) { value } } }.new
    end

    # The errors of all the methods, once: each gives the same.
    def attribute_errors(klass, input)
      failures = [klass.validate_attributes(input), klass.validate_attributes_to_h(input), klass.cased(:camel).validate_attributes_to_wire(input)]
      lists = failures.map { |failure| failure.errors.map { |error| [error.path, error.code, error.input] } }
      expect(lists.uniq.size).to eq(1)
      expect(failures.map(&:input)).to all(equal(input))
      lists.first
    end

    it "reads an object's fields by its readers, in nested objects, lists and maps too" do
      result = order.validate_attributes(record)
      expect(result).to be_an_instance_of(order)
      expect(result).to eq(order.new(**dumped))
      expect(order.validate_attributes_to_h(record)).to eq(dumped)
    end

    it "reads a Hash with Symbol or String keys, the Symbol first" do
      expect(order.validate_attributes_to_h(dumped)).to eq(dumped)
      expect(order.validate_attributes_to_h("id" => 7, "home" => { "city" => "Kyiv" })).to eq(id: 7, home: { city: "Kyiv" }, past: [], by_name: {}, state: "new")
      expect(address.validate_attributes_to_h("city" => "String", city: "Symbol")).to eq(city: "Symbol")
      expect(address.validate_attributes_to_h(Hash.new { |_, key| "made up for #{key}" }.merge!("city" => "Kyiv"))).to eq(city: "Kyiv")
    end

    it "uses a key: for String keys only: readers and Symbols have the field's own name" do
      office = dto("AttributeOffice") { Field(Integer, key: "daily-capacity"); attr_reader :daily_capacity }
      inputs = [reader(daily_capacity: 1), { daily_capacity: 1 }, { "daily-capacity" => 1 }, { "daily_capacity" => 1 }, { "daily-capacity" => 1, "daily_capacity" => 2 }]
      expect(inputs.map { |input| office.validate_attributes_to_h(input) }.uniq).to eq([{ daily_capacity: 1 }])
      expect(attribute_errors(office, { "daily-capacity": 1 })).to eq([[[:"daily-capacity"], :missing, { "daily-capacity": 1 }]])
      expect(attribute_errors(office, reader(daily_capacity: "x"))).to eq([[[:"daily-capacity"], :int_parsing, "x"]])
    end

    it "takes an attribute that is not there, or is Unset, for a missing key" do
      patch = dto("AttributePatch") do
        Field(Optional[Integer], default: 1); attr_reader :a
        Field(Optional[Integer], default: Unset); attr_reader :b
        Field(Any, default: nil); attr_reader :c
      end
      expect(patch.validate_attributes_to_h(Object.new)).to eq(a: 1, c: nil)
      expect(patch.validate_attributes_to_h(reader(a: Unset, b: Unset, c: Unset))).to eq(a: 1, c: nil)
      expect(patch.validate_attributes_to_h(a: Unset, "a" => 3)).to eq(a: 3, c: nil)
      expect(patch.validate_attributes_to_h(reader(a: nil, b: nil, c: nil))).to eq(a: nil, b: nil, c: nil)
      expect(patch.validate_attributes(Object.new).b).to equal(Unset)
      object = Object.new
      expect(attribute_errors(address, object)).to eq([[[:city], :missing, object]])
    end

    it "never calls a private reader, nor reads what no field declares" do
      hidden = Class.new { private def city = "Kyiv" }.new
      expect(attribute_errors(address, hidden)).to eq([[[:city], :missing, hidden]])
      noisy = Class.new { def city = "Kyiv"; def zip = raise("read") }.new
      expect(address.validate_attributes_to_h(noisy)).to eq(city: "Kyiv")
      expect(dto("AttributeStrict", extra: :forbid) { Field(Integer); attr_reader :id }.validate_attributes_to_h(id: 1, other: 2)).to eq(id: 1)
    end

    it "keeps an instance of the class, or of a subclass, and dumps it as its class declares" do
      home = address.new(city: "Kyiv")
      special = Class.new(address) { Field(Integer); attr_reader :zip }
      stub_const("AttributeSpecial", special)
      expect(address.validate_attributes(home)).to equal(home)
      expect(order.validate_attributes(id: 1, home: home, past: [special.new(city: "Lviv", zip: 1)]).home).to equal(home)
      expect(address.validate_attributes_to_h(special.new(city: "Lviv", zip: 1))).to eq(city: "Lviv")
      expect(order.validate_attributes_to_h(id: 1, past: [special.new(city: "Lviv", zip: 1)])[:past]).to eq([{ city: "Lviv" }])
    end

    it "reads an instance of another model class by its readers" do
      other = dto("AttributeOther") { Field(String); attr_reader :city; Field(Integer); attr_reader :zip }
      expect(address.validate_attributes(other.new(city: "Kyiv", zip: 1))).to eq(address.new(city: "Kyiv"))
    end

    it "takes any object with to_ary for a list, also inside a list" do
      association = Struct.new(:to_ary)
      grid = dto("AttributeGrid") { Field(List[List[Integer]]); attr_reader :rows }
      expect(order.validate_attributes_to_h(id: 1, past: association.new([place.new("Lviv")]))[:past]).to eq([{ city: "Lviv" }])
      expect(grid.validate_attributes_to_h(rows: association.new([association.new([1, "2"]), [3]]))).to eq(rows: [[1, 2], [3]])
      expect(attribute_errors(grid, { rows: association.new([[1], association.new([2, "x"])]) })).to eq([[[:rows, 1, 1], :int_parsing, "x"]])
      nothing = association.new(nil)
      expect(attribute_errors(grid, { rows: nothing })).to eq([[[:rows], :list_type, nothing]])
    end

    it "refuses plain data where an object or a Hash belongs" do
      [nil, true, false, "text", :symbol, 1, 1.5, [], [[:city, "Kyiv"]]].each do |value|
        expect(attribute_errors(address, value)).to eq([[[], :model_type, value]])
        expect(address.validate_attributes(value)).to eq(address.validate(nil))
        expect(attribute_errors(order, { id: 1, past: [value] })).to eq([[[:past, 0], :model_type, value]])
      end
    end

    it "reports every error with its path and its value, like validate" do
      bad = row.new(0, place.new("K"), [place.new("Lviv"), place.new(nil), 5], { "work" => {} }, 3)
      expect(attribute_errors(order, bad)).to eq(
        [[[:id], :greater_than, 0], [%i[home city], :string_too_short, "K"], [[:past, 1, :city], :string_type, nil], [[:past, 2], :model_type, 5],
         [[:by_name, "work", :city], :missing, {}], [[:state], :string_type, 3]]
      )
      same = { "id" => 0, "home" => { "city" => "K" }, "past" => [{ "city" => "Lviv" }, { "city" => nil }, 5], "by_name" => { "work" => {} }, "state" => 3 }
      expect(order.validate_attributes(bad)).to eq(order.validate(same))
    end

    it "lets an error of a reader out, and calls each reader once for valid input" do
      failing = Class.new { def city = raise(IOError, "gone") }.new
      expect { address.validate_attributes(failing) }.to raise_error(IOError, "gone")
      counted = Class.new { attr_reader :calls; def city = (@calls = @calls.to_i + 1) && "Kyiv" }.new
      address.validate_attributes_to_h(counted)
      expect(counted.calls).to eq(1)
    end

    it "runs the class's custom validators, and leaves Any and AnyOf values as given" do
      model = dto("AttributeCustom") do
        Field(String); attr_reader :word
        Field(Optional[Integer], default: nil); attr_reader :size
        Field(List[AttributeAddress], default: -> { [] }); attr_reader :places
        Field(Any, default: nil); attr_reader :any
        Field(AnyOf[Integer, String], default: 0); attr_reader :either

        Validates(:word)
        def self.up(value) = value == "no" ? Adornment::Model.error("refused") : value.upcase
        Validates(:size)
        def self.sized(value) = value || -1
        Validates(:places)
        def self.named(value) = value.sort_by(&:city)
      end
      input = { word: "a", size: nil, places: [place.new("Lviv"), place.new("Kyiv")], any: { b: 1 }, either: "7" }
      result = { word: "A", size: -1, places: [{ city: "Kyiv" }, { city: "Lviv" }], any: { b: 1 }, either: "7" }
      expect(model.validate_attributes_to_h(input)).to eq(result)
      expect(model.validate_attributes(input).to_h).to eq(result)
      expect(model.validate_attributes_to_h(word: "a")).to include(size: nil)
      expect(attribute_errors(model, { word: "no" })).to eq([[[:word], :custom, "no"]])
    end

    it "stores frozen copies of the object's Strings and lists, and leaves its own alone" do
      words = dto("AttributeWords") { Field(List[String]); attr_reader :list; Field(String); attr_reader :one }
      input = { list: [+"a"], one: +"b" }
      result = words.validate_attributes(input)
      expect([result.list, result.list.first, result.one]).to all(be_frozen)
      expect([input[:list], input[:list].first, input[:one]].map(&:frozen?)).to eq([false] * 3)
    end

    it "keeps max_depth, so objects in a circle end in an error" do
      node = dto("AttributeNode", max_depth: 3) { Field(Optional[AttributeNode], default: nil); attr_reader :next }
      link = Struct.new(:next)
      expect(node.validate_attributes_to_h(link.new(link.new(link.new(link.new))))).to eq(next: { next: { next: { next: nil } } })
      circle = link.new
      circle.next = circle
      expect(attribute_errors(node, circle)).to eq([[[:next] * 4, :depth_exceeded, circle]])
      wrap = dto("AttributeWrap") { Field(AttributeNode); attr_reader :node }
      expect(attribute_errors(wrap, { node: circle })).to eq([[[:node] + ([:next] * 4), :depth_exceeded, circle]])
      deepest = dto("AttributeDeepest", max_depth: 256) { Field(Optional[AttributeDeepest], default: nil); attr_reader :next }
      expect(Fiber.new { deepest.validate_attributes(circle).errors.first.path.size }.resume).to eq(257)
    end

    it "writes a casing in one pass (validate_attributes_to_wire)" do
      model = dto("AttributeWire") do
        Field(Integer); attr_reader :user_id
        Field(Optional[AttributeWire], default: Unset); attr_reader :next_one
        Field(Map[String, Integer], default: -> { {} }); attr_reader :by_kind
      end
      camel = model.cased(:camel)
      input = reader(user_id: "1", next_one: { user_id: 2 }, by_kind: { "home_office" => 3 })
      wire = { "userId" => 1, "nextOne" => { "userId" => 2, "byKind" => {} }, "byKind" => { "homeOffice" => 3 } }
      expect(camel.validate_attributes_to_wire(input)).to eq(wire)
      expect(camel.validate_attributes_to_wire(model.validate_attributes(input))).to eq(wire)
      expect(model.cased(:declared).validate_attributes_to_wire(input)).to eq(model.validate_attributes(input).to_wire)
      expect(attribute_errors(model, { user_id: "x", "userId" => 1 })).to eq([[[:user_id], :int_parsing, "x"]])
      expect(attribute_errors(model, { "userId" => 1 }).map(&:first)).to eq([[:user_id]])
    end

    it "reads the attributes of a class that declares Symbol keys the same way" do
      symbols = dto("AttributeSymbols", keys: :symbol) { Field(Integer); attr_reader :id }
      expect([{ id: 1 }, { "id" => 1 }, reader(id: 1)].map { |input| symbols.validate_attributes_to_h(input) }.uniq).to eq([{ id: 1 }])
    end

    it "reads an object that says it is nil (a null object) like any other" do
      null = Class.new(place) { def nil? = true }.new("Kyiv")
      nulls = Struct.new(:to_ary) { def nil? = true }.new([null])
      city = { city: "Kyiv" }
      expect(address.validate_attributes_to_h(null)).to eq(city)
      [[null], nulls].each do |past|
        input = { id: 1, home: null, past: past, by_name: { "work" => null } }
        result = { id: 1, home: city, past: [city], by_name: { "work" => city }, state: "new" }
        expect(order.validate_attributes_to_h(input)).to eq(result)
        expect(order.validate_attributes(input).to_h).to eq(result)
      end
    end

    it "keeps an instance of the class where an object would be nested too deep" do
      kept = dto("AttributeKept", max_depth: 3) do
        Field(Optional[AttributeKept], default: nil); attr_reader :one
        Field(List[AttributeKept], default: -> { [] }); attr_reader :many
        Field(Map[String, AttributeKept], default: -> { {} }); attr_reader :named
      end
      camel = kept.cased(:camel)
      own = kept.new
      places = { one: [->(value) { { one: value } }, :one.to_proc],
                 many: [->(value) { { many: [value] } }, ->(node) { node.many.first }],
                 named: [->(value) { { named: { "a" => value } } }, ->(node) { node.named.fetch("a") }] }
      places.each do |name, (wrap, unwrap)|
        nested = ->(value) { 4.times.reduce(value) { |inner, _| wrap.(inner) } }
        expect(attribute_errors(kept, nested.({})).map { |error| error[1] }).to eq([:depth_exceeded]), name.to_s
        result = kept.validate_attributes(nested.(own))
        expect(4.times.reduce(result) { |node, _| unwrap.(node) }).to equal(own), name.to_s
        expect(kept.validate_attributes_to_h(nested.(own))).to eq(result.to_h), name.to_s
        expect(camel.validate_attributes_to_wire(nested.(own))).to eq(camel.to_wire(result)), name.to_s
      end
    end
  end
end

# frozen_string_literal: true

require "json"

# In Adornment::Model lexically, so class bodies written as blocks resolve the type names.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: key casing (cased)" do
    # The class's variant in a casing; skipped for an engine that compiles no casings.
    def cased(klass, casing)
      name = Engine.resolve(klass)
      skip("engine #{name.inspect} does not compile casings") unless Engine.fetch(name).respond_to?(:install_casing)
      klass.cased(casing)
    end

    let!(:address) do
      dto("CasedAddress") do
        Field(String); attr_reader :line_one
        Field(String, default: "UA"); attr_reader :country_code
      end
    end
    let!(:user) do
      address = self.address
      dto("CasedUser", extra: :forbid) do
        Field(Integer, gt: 0); attr_reader :user_id
        Field(String); attr_reader :full_name
        Field(Integer, key: "ID", default: 0); attr_reader :legacy_id
        Field(address); attr_reader :home_address
        Field(List[address], default: -> { [] }); attr_reader :past_addresses
        Field(Map[String, address], default: -> { {} }); attr_reader :addresses_by_label
        Field(Any, default: nil); attr_reader :extra_data
      end
    end
    let(:camel_input) do
      { "userId" => "5", "fullName" => "Ann", "ID" => 9, "homeAddress" => { "lineOne" => "1 Main St" },
        "pastAddresses" => [{ "lineOne" => "2 Elm St", "countryCode" => "PL" }],
        "addressesByLabel" => { "homeOffice" => { "lineOne" => "3 Oak St" } }, "extraData" => { "a_b" => 1 } }
    end
    let(:ruby_values) do
      { user_id: 5, full_name: "Ann", legacy_id: 9, home_address: { line_one: "1 Main St", country_code: "UA" },
        past_addresses: [{ line_one: "2 Elm St", country_code: "PL" }],
        addresses_by_label: { "home_office" => { line_one: "3 Oak St", country_code: "UA" } }, extra_data: { "a_b" => 1 } }
    end
    let(:declared_input) { JSON.parse(JSON.generate(ruby_values)).except("legacy_id").merge("ID" => 9) }
    let(:camel_output) do
      { "userId" => 5, "fullName" => "Ann", "ID" => 9, "homeAddress" => { "lineOne" => "1 Main St", "countryCode" => "UA" },
        "pastAddresses" => [{ "lineOne" => "2 Elm St", "countryCode" => "PL" }],
        "addressesByLabel" => { "homeOffice" => { "lineOne" => "3 Oak St", "countryCode" => "UA" } }, "extraData" => { "a_b" => 1 } }
    end

    it "reads fields, nested classes and map keys in the casing, and keeps Ruby names in to_h" do
      result = cased(user, :camel).validate(camel_input)
      expect(result).to be_a(user)
      expect(result.to_h).to eq(ruby_values)
      expect(result.addresses_by_label.frozen?).to be(true)
    end

    it "reads each casing, a field's own key: kept" do
      { snake: %w[user_id full_name home_address line_one], pascal: %w[UserId FullName HomeAddress LineOne],
        kebab: %w[user-id full-name home-address line-one] }.each do |casing, (id, name, home, line)|
        result = cased(user, casing).validate(id => 1, name => "A", "ID" => 2, home => { line => "x" })
        expect([result.user_id, result.full_name, result.legacy_id, result.home_address.line_one]).to eq([1, "A", 2, "x"])
      end
    end

    it "takes a declared name of a renamed field as an undeclared key" do
      failure = cased(user, :camel).validate(camel_input.merge("full_name" => "B", "legacy_id" => 1))
      expect(error_list(failure)).to eq([[["full_name"], :extra_forbidden], [["legacy_id"], :extra_forbidden]])
      loose = dto("CasedLoose") { Field(String, default: "-"); attr_reader :full_name }
      expect(cased(loose, :camel).validate("full_name" => "B").full_name).to eq("-")
    end

    it "locates errors in the input as sent, and reads each error's input there" do
      failure = cased(user, :camel).validate(
        "userId" => 0, "fullName" => 1, "homeAddress" => { "lineOne" => 2 }, "pastAddresses" => [{}],
        "addressesByLabel" => { "homeOffice" => { "lineOne" => 3 } }
      )
      expect(error_list(failure)).to eq([
                                          [[:userId], :greater_than], [[:fullName], :string_type], [[:homeAddress, :lineOne], :string_type],
                                          [[:pastAddresses, 0, :lineOne], :missing], [[:addressesByLabel, "homeOffice", :lineOne], :string_type]
                                        ])
      expect(failure.errors.map(&:input)).to eq([0, 1, 2, {}, 3])
    end

    it "reads map keys into snake_case before their checks, and reports two keys that are one" do
      flags = dto("CasedFlags") do
        Field(Map[Key[String, in: %w[dark_mode beta_access]], Integer], default: -> { {} }); attr_reader :feature_flags
        Field(Map[Integer, String], default: -> { {} }); attr_reader :by_id
        Field(Map[Symbol, Integer], default: -> { {} }); attr_reader :by_symbol
      end
      variant = cased(flags, :camel)
      result = variant.validate("featureFlags" => { "darkMode" => 1 }, "byId" => { 7 => "x" }, "bySymbol" => { "someKey" => 2 })
      expect([result.feature_flags, result.by_id, result.by_symbol]).to eq([{ "dark_mode" => 1 }, { 7 => "x" }, { some_key: 2 }])
      failure = variant.validate("featureFlags" => { "lightMode" => 1, "darkMode" => 1, "dark_mode" => 2 })
      expect(error_list(failure)).to eq([[[:featureFlags, "lightMode", :"[key]"], :literal_error], [[:featureFlags, "dark_mode", :"[key]"], :duplicate_key]])
      expect(failure.errors.map(&:input)).to eq(%w[lightMode dark_mode])
    end

    it "refuses a map key that is not valid text as the declared names do, never raising" do
      by_text = dto("CasedKeyText") { Field(Map[String, Integer]); attr_reader :entries }
      by_symbol = dto("CasedKeySymbol") { Field(Map[Symbol, Integer]); attr_reader :entries }
      by_number = dto("CasedKeyNumber") { Field(Map[Integer, Integer]); attr_reader :entries }
      broken = ["\xFFb", "aB\xC3", "aB".encode("UTF-16LE"), "".encode("UTF-16BE"), "aB".dup.force_encoding("UTF-7")]
      cased(by_text, :camel).validate("entries" => { "" => 1 }) # an empty key read before the empty UTF-16 one
      { by_text => :string_unicode, by_symbol => :string_unicode, by_number => :int_parsing }.each do |klass, code|
        broken.each do |key|
          input = { "entries" => { key => 1, "7" => 2 } }
          expected = [[[:entries, key, :"[key]"], code]]
          %i[camel kebab].each { |casing| expect(error_list(cased(klass, casing).validate(input))).to eq(expected) }
          expect(error_list(klass.validate(input))).to eq(expected)
        end
      end
      expect(error_list(cased(by_text, :camel).validate_json("{\"entries\":{\"\xFFb\":1}}")).first.last)
        .to eq(:json_invalid).or eq(:string_unicode)
    end

    it "reads a map key of the caller's own as it finds it: never frozen, a String subclass as a plain String" do
      scores = dto("CasedKeyOwn") { Field(Map[String, Integer]); attr_reader :entries }
      own = +"own_key_1"
      loud = Class.new(String) { %i[length empty? encoding match? gsub tr].each { |name| define_method(name) { |*| raise "called #{name}" } } }
      entries = {}.compare_by_identity
      entries[own] = 1
      entries[loud.new("sub_key")] = 2
      expect(cased(scores, :camel).validate("entries" => entries).entries).to eq("own_key_1" => 1, "sub_key" => 2)
      expect(own).not_to be_frozen
      written = cased(scores, :snake).to_wire(scores.validate("entries" => { "sub_key" => 2 }))
      expect(written.fetch("entries").keys.map(&:class)).to eq([String])
    end

    it "reads JSON text in the casing" do
      variant = cased(user, :camel)
      expect(variant.validate_json(JSON.generate(camel_input)).to_h).to eq(ruby_values)
      expect(error_list(variant.validate_json('{"userId": 1}'))).to eq([[[:fullName], :missing], [[:homeAddress], :missing]])
    end

    it "writes every level in the casing (to_wire), Any data as it is" do
      variant = cased(user, :camel)
      expect(variant.to_wire(variant.validate(camel_input))).to eq(camel_output)
      inside = user.new(user_id: 5, full_name: "Ann", home_address: address.new(line_one: "x"), extra_data: [address.new(line_one: "x")])
      expect(inside).to be_a(user)
      expect(variant.to_wire(inside)["extraData"]).to eq([{ "lineOne" => "x", "countryCode" => "UA" }])
    end

    it "validates declared names and writes the casing in one pass (validate_to_wire)" do
      variant = cased(user, :camel)
      expect(variant.validate_to_wire(declared_input)).to eq(camel_output)
      expect(variant.validate_to_wire(declared_input)).to eq(variant.to_wire(user.validate(declared_input)))
      expect(error_list(variant.validate_to_wire(declared_input.merge("user_id" => 0)))).to eq([[[:user_id], :greater_than]])
    end

    it "writes map keys and map defaults in the casing, Symbols as Strings, and raises for two keys written as one" do
      labels = dto("CasedLabels") do
        Field(Map[String, Integer], default: -> { { "home_office" => 1 } }); attr_reader :counts
        Field(Map[Symbol, Integer], default: -> { {} }); attr_reader :by_symbol
      end
      variant = cased(labels, :kebab)
      expect(variant.validate_to_wire({})).to eq("counts" => { "home-office" => 1 }, "by-symbol" => {})
      expect(variant.validate_to_wire("by_symbol" => { "a_b" => 1 })).to eq("counts" => { "home-office" => 1 }, "by-symbol" => { "a-b" => 1 })
      expect(variant.to_wire(labels.new(counts: { "a_b" => 1 }))).to eq("counts" => { "a-b" => 1 }, "by-symbol" => {})
      expect { variant.validate_to_wire("counts" => { "a_b" => 1, "a-b" => 2 }) }.to raise_error(Casing::KeyConflict, 'map keys "a_b" and "a-b" are both "a-b" in kebab casing')
      expect { variant.to_wire(labels.new(counts: { "a_b" => 1, "aB" => 2 })) }.to raise_error(Casing::KeyConflict)
    end

    it "leaves unset fields out" do
      sparse = dto("CasedSparse") { Field(Optional[String], default: Unset); attr_reader :break_start }
      variant = cased(sparse, :camel)
      expect([variant.validate({}).break_start, variant.validate("breakStart" => nil).break_start]).to eq([Unset, nil])
      expect([variant.validate_to_wire({}), variant.to_wire(sparse.validate("break_start" => "9"))]).to eq([{}, { "breakStart" => "9" }])
    end

    it "reads a recursive class and an AnyOf's model members in the casing" do
      node = dto("CasedNode", max_depth: 3) do
        Field(String); attr_reader :node_name
        Field(List[self], default: -> { [] }); attr_reader :child_nodes
      end
      variant = cased(node, :camel)
      tree = variant.validate("nodeName" => "a", "childNodes" => [{ "nodeName" => "b", "childNodes" => [{ "nodeName" => "c" }] }])
      expect(variant.to_wire(tree)).to eq("nodeName" => "a", "childNodes" => [{ "nodeName" => "b", "childNodes" => [{ "nodeName" => "c", "childNodes" => [] }] }])
      deep = { "nodeName" => "a", "childNodes" => [{ "nodeName" => "b", "childNodes" => [{ "nodeName" => "c", "childNodes" => [{ "nodeName" => "d", "childNodes" => [{ "nodeName" => "e" }] }] }] }] }
      expect(error_list(variant.validate(deep)).map(&:last)).to eq([:depth_exceeded])

      address = self.address
      either = dto("CasedEither") { Field(AnyOf[String, address]); attr_reader :place }
      expect(cased(either, :camel).validate("place" => { "lineOne" => "x" }).place).to eq(address.new(line_one: "x"))
      expect(cased(either, :camel).validate("place" => "here").place).to eq("here")
    end

    it "leaves the class and its other callers on the declared names" do
      cased(user, :camel)
      expect(user.validate(declared_input).to_h).to eq(ruby_values)
      expect(user.cased(:camel)).to equal(user.cased(:camel))
      expect(user.cased(:camel)).to be_frozen
      expect(user.cased(:declared).validate(camel_input)).to be_a(Failure)
    end

    it "refuses two fields one casing names alike, Symbol-keyed classes and unknown casings" do
      clash = dto("CasedClash") do
        Field(Integer); attr_reader :line_1
        Field(Integer); attr_reader :line1
      end
      expect { cased(clash, :camel) }.to raise_error(DefinitionError, /are both "line1" in camel casing/)
      symbols = dto("CasedSymbols", keys: :symbol) { Field(Integer); attr_reader :a }
      expect { cased(symbols, :camel) }.to raise_error(ArgumentError, /keys: :symbol/)
      expect { cased(user, :upper) }.to raise_error(ArgumentError, /casing must be one of/)
    end

    it "keeps a cycle inside an Any as stored where it closes" do
      any = dto("CasedCycle") { Field(Any); attr_reader :any_data }
      cycle = [1]
      cycle << cycle
      instance = any.validate!("any_data" => cycle)
      written = cased(any, :camel).to_wire(instance)["anyData"]
      expect([written[0], written.frozen?]).to eq([1, false])
      expect(written[1]).to equal(instance.any_data)
    end

    it "refuses a class that nests one it cannot case, on every call, and leaves the others usable" do
      dto("CasedSymbolLeaf", keys: :symbol) { Field(Integer); attr_reader :a_b }
      dto("CasedClashLeaf") do
        Field(Integer); attr_reader :line_1
        Field(Integer); attr_reader :line1
      end
      good = dto("CasedGoodLeaf") { Field(Integer); attr_reader :a_b }
      { CasedSymbolLeaf => [ArgumentError, /CasedSymbolLeaf reads Symbol keys/],
        CasedClashLeaf => [DefinitionError, /CasedClashLeaf: .* are both "line1" in camel casing/] }.each do |bad, (error, message)|
        middle = dto("CasedMiddle") do
          Field(CasedGoodLeaf); attr_reader :good_leaf
          Field(List[bad], default: []); attr_reader :bad_leaves
          Field(Optional[self], default: nil); attr_reader :next_one
        end
        outer = dto("CasedOuter") { Field(CasedMiddle); attr_reader :middle_one }
        2.times do
          expect { cased(outer, :camel) }.to raise_error(error, message)
          expect { cased(middle, :camel) }.to raise_error(error, message)
        end
        input = { "middle_one" => { "good_leaf" => { "a_b" => 1 } } }
        expect(outer.validate(input).to_wire).to eq("middle_one" => { "good_leaf" => { "a_b" => 1 }, "bad_leaves" => [], "next_one" => nil })
      end
      variant = cased(good, :camel)
      expect(variant.to_wire(variant.validate("aB" => 1))).to eq("aB" => 1)
    end

    it "refuses a class with one it cannot case inside an AnyOf, on every call" do
      dto("CasedEitherLeaf", keys: :symbol) { Field(Integer); attr_reader :a_b }
      either = dto("CasedEitherOuter") { Field(List[AnyOf[Integer, CasedEitherLeaf]]); attr_reader :the_items }
      2.times { expect { cased(either, :camel) }.to raise_error(ArgumentError, /CasedEitherLeaf reads Symbol keys/) }
      expect(either.validate("the_items" => [1, { "a_b" => 2 }]).to_h).to eq(the_items: [1, { a_b: 2 }])
    end

    it "writes a default when it is used: a new one each time, and one it cannot write raises only then" do
      either = dto("CasedDefaults") do
        Field(Map[String, Integer], default: { "a_b" => 1 }); attr_reader :good_map
        Field(Map[String, Integer], default: { "a_b" => 1, "aB" => 2 }); attr_reader :bad_map
      end
      variant = cased(either, :camel)
      given = { "bad_map" => { "x_y" => 1 } }
      2.times do
        written = variant.validate_to_wire(given)
        expect(written).to eq("goodMap" => { "aB" => 1 }, "badMap" => { "xY" => 1 })
        written["goodMap"]["mine"] = 1
        expect { variant.validate_to_wire({}) }.to raise_error(Casing::KeyConflict)
      end
      plain = dto("DumpedDefaults") { Field(List[Integer], default: [1]); attr_reader :ids }
      ids = plain.validate_to_h({})[:ids]
      ids << 2 unless ids.frozen?
      expect(plain.validate_to_h({})).to eq(ids: [1])
    end

    it "reads a map key that is a String subclass as a plain copy: its own eql? and hash never run" do
      klass = dto("CasedHostileKeys") { Field(Map[String, Integer]); attr_reader :by_name }
      variant = cased(klass, :camel)
      expect(variant.validate("byName" => { "someKey" => 1 }).by_name).to eq("some_key" => 1)
      liar = Class.new(String) do
        def eql?(*) = raise("eql? called")
        def ==(*) = raise("== called")
        def hash = raise("hash called")
      end
      keyed = {}.compare_by_identity
      keyed[liar.new("someKey")] = 2
      expect(variant.validate("byName" => keyed).by_name).to eq("some_key" => 2)
    end
  end
end

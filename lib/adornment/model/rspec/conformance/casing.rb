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
  end
end

# frozen_string_literal: true

# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: nested DTOs" do
    let!(:geo) { dto("Geo", mode: :strict) { Field(Float, ge: -90.0, le: 90.0); attr_reader :lat } }
    let!(:address) do
      dto("Address", extra: :forbid) do
        Field(String, pattern: /\A\d{5}\z/)
        attr_reader :zip

        Field(Optional[Geo], default: nil)
        attr_reader :geo
      end
    end
    let!(:customer) do
      dto("Customer") do
        Field(String)
        attr_reader :name

        Field(Address)
        attr_reader :address
      end
    end
    let(:valid) { { "name" => "Ada", "address" => { "zip" => "12345", "geo" => { "lat" => 1.5 } } } }

    it "validates three levels into frozen instances" do
      result = customer.validate(valid)
      expect(result.address).to be_a(address).and be_frozen
      expect(result.address.geo.lat).to eq(1.5)
    end

    it "reports nested errors with full paths, in input order" do
      result = customer.validate("name" => 1, "address" => { "zip" => "x", "geo" => { "lat" => "1.5" }, "q" => 1 })
      expect(error_list(result)).to eq([[[:name], :string_type], [[:address, :zip], :string_pattern_mismatch], [[:address, :geo, :lat], :float_type],
                                        [[:address, "q"], :extra_forbidden]])
      expect(result.messages).to include("address.geo.lat: Input should be a valid number")
      expect(codes(result)).to include([:address, :zip] => :string_pattern_mismatch)
    end

    it "reports a nested value that is not a Hash at the field's path" do
      expect(error_list(customer.validate("name" => "a", "address" => "12345"))).to eq([[[:address], :model_type]])
      expect(customer.validate("name" => "a", "address" => "x").errors.first.message).to eq("Input should be a valid dictionary or instance of Address")
    end

    it "keeps each class's own mode and extra, and the parent's key style" do
      symbols = dto("Symbols", keys: :symbol) { Field(Address); attr_reader :address }
      expect(symbols.validate(address: { zip: "12345" }).address.zip).to eq("12345")
      expect(error_list(symbols.validate(address: { "zip" => "12345" }))).to eq([[[:address, :zip], :missing], [[:address, "zip"], :extra_forbidden]])
      expect(error_list(customer.validate(valid.merge("address" => { "zip" => "12345", "geo" => { "lat" => 1 } }))))
        .to eq([[[:address, :geo, :lat], :float_type]]) # Geo is strict: 1 is not a Float
    end

    it "passes an instance of the nested class as it is" do
      existing = address.validate("zip" => "12345")
      expect(customer.validate("name" => "a", "address" => existing).address).to equal(existing)
      other = geo.validate("lat" => 1.0)
      expect(error_list(customer.validate("name" => "a", "address" => other))).to eq([[[:address], :model_type]])
    end

    it "supports optional nested fields and defaults" do
      holder = dto("Holder") do
        Field(Optional[Address], default: nil)
        attr_reader :a

        Field(Address, default: Address.validate!("zip" => "00000"))
        attr_reader :b

        Field(Address, default: -> { Address.validate!("zip" => "11111") })
        attr_reader :c
      end
      result = holder.validate({})
      expect([result.a, result.b.zip, result.c.zip]).to eq([nil, "00000", "11111"])
      expect(holder.validate("a" => nil).a).to be_nil
      expect { dto { Field(Address, default: Geo.validate!("lat" => 1.0)) } }.to raise_error(Adornment::Model::DefinitionError, /must be a Address instance/)
      expect { dto { Field(Address, in: [1]) } }.to raise_error(Adornment::Model::DefinitionError, /allowed: none/)
    end

    it "supports a class nested in itself" do
      node = dto("Node") do
        Field(Integer)
        attr_reader :v

        Field(Optional[Node], default: nil)
        attr_reader :next
      end
      result = node.validate("v" => 1, "next" => { "v" => 2, "next" => { "v" => 3 } })
      expect(result.next.next.v).to eq(3)
      expect(error_list(node.validate("v" => 1, "next" => { "v" => 2, "next" => { "v" => "x" } }))).to eq([[[:next, :next, :v], :int_parsing]])
    end

    it "puts an item index after the field's path (array items, used from phase 4)" do
      item = Adornment::Model::Error.of([].freeze, :string_type)
      nested = Adornment::Model::Failure.new([Adornment::Model::Error.of([:zip].freeze, :string_pattern_mismatch, { pattern: "a" }.freeze)])
      failure = Adornment::Model::Failure.new([Adornment::Model::Nested.new([:tags].freeze, 3, item), Adornment::Model::Nested.new([:items].freeze, 0, nested)])
      expect(failure.errors.map(&:path)).to eq([[:tags, 3], [:items, 0, :zip]])
    end

    it "raises nested paths from validate!" do
      expect { customer.validate!("name" => "a", "address" => { "zip" => "x" }) }
        .to raise_error(Adornment::Model::ValidationError, /Customer is invalid: address.zip: String should match pattern/)
    end

    it "keeps flat failures' nodes as they were stored, and flattens nested ones on read" do
      flat = address.validate("zip" => "x")
      expect(flat.nodes).to all(be_an_instance_of(Adornment::Model::Error))
      expect(flat.errors).to eq(flat.nodes)
      deep = customer.validate("name" => "a", "address" => { "zip" => "x" })
      expect(deep.errors).to eq(deep.errors)
      expect(deep.errors.first.path).to eq([:address, :zip]).and be_frozen
    end

    it "takes a Failure given as a value for any other object, not for the errors of that place" do
      klass = dto("Places") do
        Field(Address)
        attr_reader :one

        Field(Optional[Address], default: nil)
        attr_reader :maybe

        Field(List[Address], default: [])
        attr_reader :many

        Field(Map[String, Address], default: {})
        attr_reader :named
      end
      good = { "zip" => "01001" }
      failure = address.validate("zip" => "x")
      expect(failure).to be_failure
      input = { "one" => failure, "maybe" => failure, "many" => [good, failure], "named" => { "k" => failure } }
      expected = [[[:one], :model_type], [[:maybe], :model_type], [[:many, 1], :model_type], [[:named, "k"], :model_type]]
      expect(error_list(klass.validate(input))).to eq(expected)
      expect(error_list(klass.validate_to_h(input))).to eq(expected)
      expect(klass.validate(input).errors.map(&:input)).to all(equal(failure))
      expect(error_list(Adornment::Model::TypeAdapter[address].validate(failure))).to eq([[[], :model_type]])
    end
  end
end

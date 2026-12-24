# frozen_string_literal: true

# Public behavior frozen for 0.1.0: changing one of these is a breaking change, decided on
# purpose, never a side effect.
RSpec.describe "Public API snapshot (0.1.0)" do
  describe "the default configuration" do
    it "ignores undeclared keys (extra: :ignore)" do
      expect(Model::DEFAULT_CONFIG.extra).to eq(:ignore)

      user = dto("User") { Field(Integer); attr_reader :id }
      expect(user.model_config.extra).to eq(:ignore)
      expect(user.validate("id" => 1, "role" => "root")).to have_attributes(class: user, id: 1)
    end

    it "is mode: :lax, keys: :string, max_depth: 64, pattern_timeout: nil, engine: nil, frozen: true" do
      expect(Model::DEFAULT_CONFIG.to_h).to eq(mode: :lax, extra: :ignore, keys: :string, max_depth: 64, pattern_timeout: nil, engine: nil, frozen: true)
    end
  end

  describe "to_h" do
    let(:address) { dto("Address") { Field(String); attr_reader :city } }
    let(:user) do
      address = self.address
      dto("User") do
        Field(Integer)
        attr_reader :id

        Field(address)
        attr_reader :home

        Field(List[address])
        attr_reader :past

        Field(Map[String, address])
        attr_reader :by_name
      end
    end

    it "keys fields by Symbol at every level; map keys stay as given" do
      input = { "id" => 1, "home" => { "city" => "Kyiv" }, "past" => [{ "city" => "Lviv" }], "by_name" => { "work" => { "city" => "Odesa" } } }
      expect(user.validate(input).to_h).to eq(id: 1, home: { city: "Kyiv" }, past: [{ city: "Lviv" }], by_name: { "work" => { city: "Odesa" } })
    end

    it "keys by Symbol under keys: :symbol too" do
      symbols = dto("Symbols", keys: :symbol) { Field(Integer); attr_reader :id }
      expect(symbols.validate(id: 1).to_h.keys).to eq([:id])
    end
  end

  describe "descriptions (since 0.2.2)" do
    it "takes title:, description:, examples: and deprecated: on a Field, and description: in Model[...]" do
      klass = dto("Described", description: "A thing.") do
        Field(Integer, title: "T", description: "D", examples: [1], deprecated: true)
        attr_reader :a
      end
      expect(klass.json_schema.except("$schema"))
        .to eq("type" => "object", "title" => "Described", "description" => "A thing.", "required" => ["a"],
               "properties" => { "a" => { "type" => "integer", "title" => "T", "description" => "D", "examples" => [1], "deprecated" => true } })
      expect(klass.schema[:description]).to eq("A thing.")
      expect(klass.schema[:fields].first).to include(title: "T", description: "D", examples: [1], deprecated: true)
    end
  end
end

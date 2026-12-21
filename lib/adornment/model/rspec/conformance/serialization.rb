# frozen_string_literal: true

# `to_h` dumps the fields as their classes declare them (Pydantic v2's model_dump default): a
# field declared `Account` that holds a subclass instance dumps only `Account`'s fields, in a
# nested field and in each list item. The generated `__model_dump` of the declared class does it.
# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: serialization (to_h)" do
    let!(:account) do
      dto("Account") do
        Field(Integer)
        attr_reader :id

        Field(String)
        attr_reader :email
      end
    end

    let!(:privileged) do
      klass = Class.new(account)
      stub_const("Privileged", klass)
      klass.class_eval do
        Field(String)
        attr_reader :secret
      end
      klass
    end

    let!(:team) do
      dto("Team") do
        Field(String)
        attr_reader :name

        Field(Account)
        attr_reader :owner

        Field(List[Account], default: [])
        attr_reader :members

        Field(Optional[Account], default: nil)
        attr_reader :backup

        Field(List[String], default: [])
        attr_reader :tags
      end
    end

    let(:admin) { privileged.validate("id" => 1, "email" => "a@x", "secret" => "hunter2") }
    let(:plain) { account.validate("id" => 2, "email" => "b@x") }

    def contains_secret?(value)
      case value
      when Hash then value.key?(:secret) || value.each_value.any? { |v| contains_secret?(v) }
      when Array then value.any? { |v| contains_secret?(v) }
      else value == "hunter2"
      end
    end

    it "dumps a subclass instance held by a field with the declared class's fields only" do
      result = team.validate("name" => "core", "owner" => admin)
      expect(result.owner).to equal(admin) # the instance is kept as it is
      expect(result.to_h).to eq(name: "core", owner: { id: 1, email: "a@x" }, members: [], backup: nil, tags: [])
      expect(contains_secret?(result.to_h)).to be(false)
    end

    it "dumps each list item with the declared item class" do
      result = team.validate("name" => "core", "owner" => plain, "members" => [admin, plain, { "id" => 3, "email" => "c@x" }], "backup" => admin)
      expect(result.to_h[:members]).to eq([{ id: 1, email: "a@x" }, { id: 2, email: "b@x" }, { id: 3, email: "c@x" }])
      expect(result.to_h[:backup]).to eq(id: 1, email: "a@x")
      expect(contains_secret?(result.to_h)).to be(false)
    end

    it "dumps an instance's own fields at the top" do
      expect(admin.to_h).to eq(id: 1, email: "a@x", secret: "hunter2")
      expect(privileged.__model_dump(admin)).to eq(admin.to_h)
      expect(account.__model_dump(admin)).to eq(id: 1, email: "a@x")
    end

    it "keeps the secret out several levels down" do
      org = dto("Org") { Field(List[Team]); attr_reader :teams }
      result = org.validate("teams" => [{ "name" => "a", "owner" => admin, "members" => [admin] }])
      expect(contains_secret?(result.to_h)).to be(false)
      expect(result.to_h[:teams].first[:owner]).to eq(id: 1, email: "a@x")
    end

    it "returns new Hashes and Arrays; the scalar values are the frozen ones" do
      result = team.validate("name" => "core", "owner" => plain, "tags" => %w[a b])
      first = result.to_h
      expect(first).not_to be_frozen
      expect(first[:tags]).to eq(%w[a b])
      expect(first[:tags]).not_to equal(result.tags)
      expect(first[:name]).to equal(result.name)
      expect(result.to_h).not_to equal(first)
    end

    it "keeps a value as it is when a subclass redeclared the field with another type" do
      retyped = Class.new(team)
      stub_const("Retyped", retyped)
      retyped.class_eval { Field(String); attr_reader :owner }
      holder = dto("Holder") { Field(Team); attr_reader :team }
      inner = retyped.validate("name" => "x", "owner" => "nobody")
      expect(holder.validate("team" => inner).to_h[:team]).to eq(name: "x", owner: "nobody", members: [], backup: nil, tags: [])
    end

    it "compares and inspects by the stored values, not the dump" do
      a = team.validate("name" => "t", "owner" => admin)
      b = team.validate("name" => "t", "owner" => account.validate("id" => 1, "email" => "a@x"))
      expect(a.to_h).to eq(b.to_h)
      expect(a).not_to eq(b) # the owners are instances of different classes
      expect(a).to eq(team.validate("name" => "t", "owner" => admin))
      expect(a.inspect).to include("#<Privileged id=1")
    end

    it "keeps eql? and hash consistent: == values that are not eql? are different keys" do
      anything = dto("Anything") { Field(Any); attr_reader :v }
      one = anything.validate("v" => 1)
      expect(one).to eq(anything.validate("v" => 1.0))
      expect(one).not_to eql(anything.validate("v" => 1.0))
      expect(one).to eql(anything.validate("v" => 1))
      expect([one, anything.validate("v" => 1.0), anything.validate("v" => 1)].uniq.size).to eq(2)
      expect({ one => true }.key?(anything.validate("v" => 1))).to be(true)
    end
  end
end

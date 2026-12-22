# frozen_string_literal: true

# Phase 5: `class Admin < User`. A child inherits its parent's fields (in their order) and config;
# a redeclared field replaces the parent's entirely, in the parent's position; new fields follow.
# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: inheritance" do
    def child(parent, name, **config, &body)
      klass = Class.new(parent)
      stub_const(name, klass)
      klass.include(Adornment::Model[**config]) unless config.empty?
      klass.class_eval(&body) if body
      klass
    end

    let!(:person) do
      dto("Person", mode: :strict, extra: :forbid) do
        Field(Integer, gt: 0)
        attr_reader :id

        Field(String, min_length: 1)
        attr_reader :name

        Field(String, default: "user")
        attr_reader :role
      end
    end

    let!(:staff) do
      child(person, "Staff") do
        Field(String, in: %w[admin ops], default: "ops")
        attr_reader :role

        Field(Optional[Integer], default: nil)
        attr_reader :level
      end
    end

    let(:input) { { "id" => 1, "name" => "Ada", "role" => "admin", "level" => 3 } }

    it "inherits the fields in their order; a redeclared field keeps its place, new fields follow" do
      expect(staff.schema[:fields].map { |f| f[:name] }).to eq(%i[id name role level])
      expect(person.schema[:fields].map { |f| f[:name] }).to eq(%i[id name role])
      expect(staff.validate(input).to_h).to eq(id: 1, name: "Ada", role: "admin", level: 3)
    end

    it "replaces a redeclared field entirely: type, constraints, default, optional" do
      expect(staff.schema[:fields][2]).to include(type: include(constraints: { in: Set["admin", "ops"] }), default: "ops")
      expect(codes(staff.validate(input.merge("role" => "user")))).to eq([:role] => :literal_error)
      expect(person.validate(input.except("level")).role).to eq("admin")
      expect(person.validate(input.except("level").merge("role" => "user")).role).to eq("user")
      expect(staff.validate(input.except("role")).role).to eq("ops")
      expect(person.validate(input.except("role", "level")).role).to eq("user")

      loose = child(person, "Loose") do
        Field(Optional[String], default: nil)
        attr_reader :id

        Field(Integer, default: 0)
        attr_reader :name
      end
      expect(loose.validate("id" => nil, "role" => "x").to_h).to eq(id: nil, name: 0, role: "x")
      expect(loose.validate("id" => "abc").to_h).to eq(id: "abc", name: 0, role: "user")
      expect(codes(loose.validate("id" => 7))).to eq([:id] => :string_type)
      expect(codes(person.validate("id" => nil))).to eq([:id] => :int_type, [:name] => :missing)
    end

    it "applies the inherited config, and a re-include merges its keys over the parent's" do
      expect(staff.model_config).to eq(person.model_config)
      expect(codes(staff.validate(input.merge("x" => 1)))).to eq(["x"] => :extra_forbidden)
      expect(codes(staff.validate(input.merge("id" => "1")))).to eq([:id] => :int_type)

      relaxed = child(staff, "Relaxed", extra: :ignore)
      expect(relaxed.model_config.to_h).to eq(mode: :strict, extra: :ignore, keys: :string, max_depth: 64, pattern_timeout: nil, engine: nil, frozen: true)
      expect(relaxed.validate(input.merge("x" => 1)).to_h).to eq(id: 1, name: "Ada", role: "admin", level: 3)
      lax = child(relaxed, "LaxRelaxed", mode: :lax)
      expect(lax.model_config.to_h).to eq(mode: :lax, extra: :ignore, keys: :string, max_depth: 64, pattern_timeout: nil, engine: nil, frozen: true)
      expect(lax.validate(input.merge("id" => "1")).id).to eq(1)
      expect(staff.model_config.extra).to eq(:forbid)
    end

    it "merges two includes in one class body, and a child's over both" do
      twice = dto("Twice", mode: :strict)
      twice.include(Adornment::Model[extra: :forbid])
      expect(twice.model_config.to_h).to include(mode: :strict, extra: :forbid)
      expect(child(twice, "TwiceChild", keys: :symbol).model_config.to_h).to include(mode: :strict, extra: :forbid, keys: :symbol)
    end

    it "reads the parent's config when the child compiles, not when it is defined" do
      base = dto("Base")
      sub = child(base, "Sub") { Field(Integer); attr_reader :n }
      base.include(Adornment::Model[mode: :strict])
      expect(sub.model_config.mode).to eq(:strict)
      expect(codes(sub.validate("n" => "1"))).to eq([:n] => :int_type)
    end

    it "registers subclasses, so compile_all! compiles them" do
      expect(Adornment::Model.classes).to include(staff, person)
    end

    it "accepts an empty child" do
      same = child(person, "Same")
      result = same.validate(input.except("level"))
      expect(result).to be_an_instance_of(same)
      expect(result.to_h).to eq(id: 1, name: "Ada", role: "admin")
    end

    it "goes down several levels" do
      lead = child(staff, "Lead") do
        Field(Integer, gt: 5)
        attr_reader :level

        Field(List[String], max_items: 2)
        attr_reader :teams
      end
      expect(lead.schema[:fields].map { |f| f[:name] }).to eq(%i[id name role level teams])
      expect(lead.validate(input.merge("level" => 9, "teams" => %w[a])).to_h).to eq(id: 1, name: "Ada", role: "admin", level: 9, teams: %w[a])
      expect(codes(lead.validate(input))).to eq([:level] => :greater_than, [:teams] => :missing)
      expect(staff.validate(input).level).to eq(3)
    end

    describe "installed methods" do
      # What compilation installs on a class: the engine's methods and the model's.
      def installed = Adornment::Model::Engine::REQUIRED +
                      Adornment::Model::Compilation::ENTRY_POINTS.flat_map { |name| [name, :"__model_#{name}"] } +
                      %i[__model_json __model_dump __model_to_wire __model_validate_to_h_str __model_validate_to_h_sym]

      # Every installed method is the class's own: a subclass never runs its parent's.
      def check_isolation
        expect(person.validate(input.except("level"))).to be_an_instance_of(person)
        expect(staff.validate(input)).to be_an_instance_of(staff)
        expect(codes(person.validate(input))).to eq(["level"] => :extra_forbidden)
        expect(staff.new(id: 1, name: "A").level).to be_nil
        expect(person.validate_to_h(input.except("level"))).to eq(person.validate(input.except("level")).to_h)
        expect(staff.validate_to_h(input)).to eq(staff.validate(input).to_h)
        expect(codes(person.validate_to_h(input))).to eq(["level"] => :extra_forbidden)
        expect([person, staff].map { |klass| klass.validate_attributes(input).class }).to eq([person, staff])
        expect([person, staff].map { |klass| klass.validate_attributes_to_h(input).size }).to eq([person, staff].map { |klass| klass.schema[:fields].size })
        [person, staff].each do |klass|
          expect(installed.map { |name| klass.method(name).owner }.uniq).to eq([klass.singleton_class])
          expect(klass.instance_method(:__model_init).owner).to eq(klass)
        end
      end

      it "have a stub on every subclass, one per method compilation installs" do
        expect(Adornment::Model::Compilation::Stubs.instance_methods(false)).to match_array(installed)
        fresh = child(person, "Fresh")
        expect(fresh.singleton_methods(false)).to be_empty
        stubs = fresh.singleton_class.ancestors[1]
        expect(stubs).not_to equal(Adornment::Model::Compilation::Stubs)
        expect(stubs.instance_methods(false)).to match_array(installed)
      end

      it "are each class's own when the parent compiles first" do
        person.__model_compile!
        check_isolation
      end

      it "are each class's own when the child compiles first" do
        staff.__model_compile!
        check_isolation
      end

      it "are each class's own when a child is defined after its parent compiled" do
        person.__model_compile!
        late = child(person, "Late") { Field(Integer); attr_reader :extra_n }
        expect(late.validate(input.except("level").merge("extra_n" => 1))).to be_an_instance_of(late)
        expect(installed.map { |name| late.method(name).owner }.uniq).to eq([late.singleton_class])
        expect(codes(person.validate(input.except("level").merge("extra_n" => 1)))).to eq(["extra_n"] => :extra_forbidden)
      end
    end

    describe "locking" do
      it "compiling a class locks its ancestors: a Field added to one raises" do
        lead = child(staff, "Lead2")
        lead.__model_compile!
        expect(person.model_compiled?).to be(true)
        expect(staff.model_compiled?).to be(true)
        expect { person.class_eval { Field(Integer); attr_reader :late } }.to raise_error(Adornment::DefinitionError, /already compiled/)
        expect { staff.class_eval { Field(Integer); attr_reader :late } }.to raise_error(Adornment::DefinitionError, /already compiled/)
        expect { person.include(Adornment::Model[mode: :lax]) }.to raise_error(Adornment::Model::DefinitionError, /already compiled/)
      end

      it "a child can still declare fields after its parent compiled" do
        person.validate({})
        expect { child(person, "Open") { Field(Integer); attr_reader :more } }.not_to raise_error
      end
    end

    describe "definition errors" do
      it "rejects an attr_reader for an inherited field without a Field above it when the class compiles" do
        bad = child(person, "Bad1") { attr_reader :name }
        2.times { expect { bad.validate({}) }.to raise_error(Adornment::Model::DefinitionError, /Bad1: the inherited field name \(declared in Person\) has a reader without a Field in Bad1/) }
        expect { child(staff, "Bad2") { attr_reader :id }.validate({}) }.to raise_error(Adornment::Model::DefinitionError, /inherited field id/)
        expect { child(person, "Fine") { attr_reader :other }.validate({}) }.not_to raise_error
      end

      it "rejects a def or a removal of an inherited field's reader when the class compiles" do
        redefined = child(person, "Redefined") { def name = "x" }
        expect { redefined.validate({}) }.to raise_error(Adornment::Model::DefinitionError, /Redefined: the inherited field name.*reader without a Field/)
        removed = child(person, "Removed") { undef_method :name }
        expect { removed.validate({}) }.to raise_error(Adornment::Model::DefinitionError, /inherited field name.*removing an inherited field is not supported/)
        hidden = child(person, "Hidden") { private :name }
        expect { hidden.validate({}) }.to raise_error(Adornment::Model::DefinitionError, /Hidden: the inherited field name.*no public reader/)
      end
    end

    describe "nesting" do
      it "takes an instance of a subclass where the parent class is declared" do
        team = dto("Team") { Field(Person); attr_reader :lead }
        member = staff.validate(input)
        expect(team.validate("lead" => member).lead).to equal(member)
        expect(team.validate("lead" => input.except("level")).lead).to be_an_instance_of(person)
      end

      it "lets a parent nest its own subclass" do
        node = dto("Node") do
          Field(Integer)
          attr_reader :n
        end
        leaf = child(node, "Leaf") { Field(Optional[Integer], default: nil); attr_reader :weight }
        node.class_eval { Field(List[Leaf], default: []); attr_reader :leaves }
        result = node.validate("n" => 1, "leaves" => [{ "n" => 2, "weight" => 3, "leaves" => [{ "n" => 4 }] }])
        expect(result.leaves.first).to be_an_instance_of(leaf)
        expect(result.leaves.first.leaves.first.to_h).to eq(n: 4, leaves: [], weight: nil)
        expect(leaf.schema[:fields].map { |f| f[:name] }).to eq(%i[n leaves weight])
        expect(leaf.schema[:recursive]).to be(true)
      end
    end

    it "compares instances of different classes as different" do
      a = person.validate(input.except("level"))
      b = child(person, "Twin").validate(input.except("level"))
      expect(a.to_h).to eq(b.to_h)
      expect(a).not_to eq(b)
    end
  end
end

# frozen_string_literal: true

# Which engine compiles a class, the capabilities check, and the contract check after install.
RSpec.describe "Model engine selection" do
  # A test engine: codegen's methods, with the features and the install it is given.
  # `skip:` removes one installed method; `stub:` puts the compiling stub back in its place.
  def fake_engine(supports: Model::IR::FEATURES, skip: nil, stub: nil)
    Module.new do
      const_set(:SUPPORTS, supports)
      define_singleton_method(:installed) { @installed ||= [] }
      define_singleton_method(:install) do |klass, ir|
        installed << klass
        Model::Engines::Codegen::Engine.install(klass, ir)
        klass.singleton_class.remove_method(skip) if skip
        klass.define_singleton_method(stub, Model::Compilation::Stubs.instance_method(stub)) if stub
      end
    end
  end

  def with_engines(**engines)
    stub_const("Adornment::Model::Engine::ENGINES", Model::Engine::ENGINES.merge(engines.transform_values { |e| -> { e } }).freeze)
  end

  around do |example|
    default = Model.default_engine
    example.run
  ensure
    Model.instance_variable_set(:@default_engine, default)
  end

  describe "resolution order" do
    it "is :codegen when nothing names an engine" do
      klass = dto { Field(Integer); attr_reader :a }
      expect(Model::Engine.resolve(klass)).to eq(:codegen)
      expect(klass.validate("a" => 1).a).to eq(1)
      expect(klass.__model_source).to include("def self.__model_validate_str")
    end

    it "takes the class's engine:, then its parent's, then default_engine" do
      fake = fake_engine
      other = fake_engine
      with_engines(fake: fake, other: other)
      parent = dto("Parent", engine: :fake) { Field(Integer); attr_reader :a }
      child = Class.new(parent)
      stub_const("Child", child)
      own = Class.new(parent) { include Model[engine: :other] }
      stub_const("Own", own)
      Model.default_engine = :other
      plain = dto("Unnamed") { Field(Integer); attr_reader :a }

      expect([parent, child, own, plain].map { |k| Model::Engine.resolve(k) }).to eq(%i[fake fake other other])
      [parent, child, own, plain].each(&:__model_compile!)
      expect(fake.installed).to eq([parent, child])
      expect(other.installed).to eq([own, plain])
    end

    it "reads default_engine when the class compiles, not when it is declared" do
      fake = fake_engine
      with_engines(fake: fake)
      klass = dto { Field(Integer); attr_reader :a }
      Model.default_engine = :fake
      klass.validate("a" => 1)
      expect(fake.installed).to eq([klass])
    end

    it "compiles each nested class with its own engine" do
      fake = fake_engine
      with_engines(fake: fake)
      inner = dto("Inner") { Field(Integer); attr_reader :a }
      outer = dto("Outer", engine: :fake) { Field(Inner); attr_reader :inner }
      expect(outer.validate("inner" => { "a" => 1 }).inner.a).to eq(1)
      expect(fake.installed).to eq([outer])
      expect(inner.__model_source).to include("def self.__model_validate_str")
    end
  end

  describe "unknown engines" do
    it "rejects an unknown engine: at include" do
      expect { dto(engine: :nope) }.to raise_error(ArgumentError, "engine: must be nil or one of :codegen, :plain, :native, got :nope")
    end

    it "rejects an unknown default_engine" do
      expect { Model.default_engine = :nope }.to raise_error(ArgumentError, /default_engine: must be one of :codegen, :plain, :native, got :nope/)
      expect(Model.default_engine).to eq(:codegen)
    end
  end

  describe "the native engine" do
    it "names the missing gem when adornment-model-native is not installed" do
      klass = dto(engine: :native) { Field(Integer); attr_reader :a }
      expect { klass.validate("a" => 1) }.to raise_error(LoadError, "engine: :native needs the adornment-model-native gem")
      expect(klass).not_to be_model_compiled
    end

    it "lets any other LoadError through (a broken native build is not a missing gem)" do
      broken = LoadError.new("cannot load such file -- adornment_model_native.bundle")
      broken.instance_variable_set(:@path, "adornment/model/native/adornment_model_native")
      allow(Model::Engine).to receive(:require).with("adornment/model/native").and_raise(broken)
      klass = dto(engine: :native) { Field(Integer); attr_reader :a }
      expect { klass.validate("a" => 1) }.to raise_error(broken)
    end
  end

  describe "the capabilities check" do
    it "raises NotImplementedError naming the engine, the class and the missing features" do
      with_engines(narrow: fake_engine(supports: %i[lax]))
      klass = dto("Tagged", engine: :narrow) do
        Field(Optional[String], pattern: /\A[a-z]+\z/, default: nil)
        attr_reader :tag
      end
      expect { klass.validate({}) }
        .to raise_error(NotImplementedError, "engine :narrow does not support :nullable, :pattern, used by Tagged")
      expect(klass).not_to be_model_compiled
    end

    it "never falls back to another engine" do
      narrow = fake_engine(supports: [])
      with_engines(narrow: narrow)
      klass = dto(engine: :narrow) { Field(Integer); attr_reader :a } # mode: :lax is a feature
      2.times { expect { klass.validate("a" => 1) }.to raise_error(NotImplementedError) }
      expect(narrow.installed).to be_empty
      expect(klass).not_to be_model_compiled
    end
  end

  describe "the contract check" do
    it "raises when the engine left a required method undefined" do
      with_engines(sloppy: fake_engine(skip: :__model_validate_sym))
      klass = dto("Sloppy", engine: :sloppy) { Field(Integer); attr_reader :a }
      expect { klass.__model_compile! }
        .to raise_error(Model::Engine::ContractError, "engine :sloppy did not define __model_validate_sym on Sloppy")
      expect(klass).not_to be_model_compiled
    end

    it "does not count a subclass's own stub as defined" do
      with_engines(sloppy: fake_engine(stub: :__model_json_sym))
      parent = dto("Base") { Field(Integer); attr_reader :a }
      child = Class.new(parent) { include Model[engine: :sloppy] }
      stub_const("Derived", child)
      expect(child.singleton_methods(false)).to include(:__model_json_sym) # the stub
      expect { child.__model_compile! }
        .to raise_error(Model::Engine::ContractError, "engine :sloppy did not define __model_json_sym on Derived")
    end
  end

  describe "IR features" do
    it "lists what a class uses, sorted, with the IR version" do
      tree = dto("Tree", mode: :strict, extra: :forbid) do
        Field(Symbol, default: :a)
        attr_reader :kind
        Field(Optional[List[Model::Boolean]], default: nil)
        attr_reader :flags
        Field(List[String, pattern: /\A[a-z]+\z/])
        attr_reader :tags
      end
      tree.class_eval do
        Field(List[Tree], default: -> { [] })
        attr_reader :children
      end
      expect(tree.schema[:version]).to eq(Model::IR::VERSION)
      expect(tree.schema[:config]).not_to have_key(:engine) # the engine is not part of the declaration
      expect(tree.schema[:features]).to eq(%i[default_factory defaults forbid lists nested nullable pattern recursive symbol])
      expect(dto { Field(Integer); attr_reader :a }.schema[:features]).to eq(%i[lax])
    end

    it "names lists of lists and item validators as features" do
      grid = dto("Grid") { Field(List[List[Integer]]); attr_reader :cells }
      checked = dto("Checked") { Field(List[Integer, validate: :ok]); attr_reader :n; def self.ok(n) = n }
      flat = dto("FlatList") { Field(List[Integer]); attr_reader :n }
      expect(grid.schema[:features]).to include(:nested_lists)
      expect(grid.schema[:features]).not_to include(:item_validators)
      expect(checked.schema[:features]).to include(:item_validators)
      expect(checked.schema[:features]).not_to include(:nested_lists)
      expect(flat.schema[:features]).not_to include(:nested_lists, :item_validators)
    end

    it "knows every feature an engine may support" do
      expect(Model::IR::FEATURES).to eq(%i[any any_of custom_validators default_factory defaults forbid item_validators lax lists map_key_constraints maps nested nested_lists nullable nullable_items pattern recursive renamed symbol temporal unset])
      expect(Model::Engines::Codegen::Engine::SUPPORTS).to eq(Model::IR::FEATURES)
      expect(Model::Engines::Plain::Engine::SUPPORTS).to eq(Model::IR::FEATURES)
    end
  end
  describe "the conformance suite's filter" do
    include Model::Conformance::Filtering

    it "skips an example whose class uses a feature the engine lacks, naming it" do
      with_engines(narrow: fake_engine(supports: %i[lax]))
      Model.default_engine = :narrow
      skipped = []
      allow(self).to receive(:skip) { |reason| skipped << reason } # the real skip would end this example
      dto { Field(Optional[Integer], default: nil); attr_reader :a }
      expect(skipped).to eq(["engine :narrow does not support :nullable"])
      expect(dto { Field(Integer); attr_reader :a }.validate("a" => "1").a).to eq(1) # lax only: runs
      expect(skipped.size).to eq(1)
    end
  end
end

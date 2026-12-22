# frozen_string_literal: true

# A class that defines an entry point itself (`def self.validate(input)`), inherits one or extends a module
# with one keeps it on every call, and `super` in it is the model's.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: a class's own entry points" do
    # What each entry point is called with; `new` takes keywords.
    entry_points = {
      validate: { "id" => 1 }, validate!: { "id" => 1 }, validate_to_h: { "id" => 1 },
      validate_attributes: Struct.new(:id).new(1), validate_attributes_to_h: Struct.new(:id).new(1),
      validate_json: '{"id":1}', validate_json!: '{"id":1}', new: { id: 1 }
    }.freeze

    let(:calls) { [] }

    def model(name = "Own", parent: nil, &body)
      return dto(name) { Field(Integer); attr_reader :id; class_eval(&body) if body } unless parent

      Class.new(parent, &body).tap { |klass| stub_const(name, klass) }
    end

    # The entry point `name`, which notes its class and calls the model's.
    def own(name)
      calls = self.calls
      Module.new do
        define_method(name) do |*args, **fields|
          calls << self
          name == :new ? super(**fields) : super(*args)
        end
      end
    end

    # The same as a method of the class itself: `def self.<name>`.
    def define_own(klass, name)
      calls = self.calls
      klass.define_singleton_method(name) do |*args, **fields|
        calls << self
        name == :new ? super(**fields) : super(*args)
      end
    end

    def call(klass, name, input) = name == :new ? klass.new(**input) : klass.public_send(name, input)

    # Three calls: before the class is compiled, and after.
    def check(klass, name, input)
      results = Array.new(3) { call(klass, name, input) }
      expect(calls).to eq([klass] * 3)
      expect(results).to all(name.end_with?("to_h") ? eq({ id: 1 }) : be_an_instance_of(klass).and(have_attributes(id: 1)))
    end

    entry_points.each do |name, input|
      describe name.to_s do
        it "is the class's own on every call" do
          klass = model
          define_own(klass, name)
          check(klass, name, input)
        end

        it "is the class's own when everything was compiled before its first call" do
          klass = model
          define_own(klass, name)
          klass.__model_compile_to_h!
          klass.__model_compile_attributes!
          check(klass, name, input)
        end

        it "is the class's own when it is defined after the class compiled" do
          klass = model
          call(klass, name, input)
          define_own(klass, name)
          klass.__model_compile_to_h! # generates more methods
          klass.__model_compile_attributes!
          check(klass, name, input)
        end

        it "is the extended module's" do
          klass = model
          klass.extend(own(name))
          check(klass, name, input)
        end

        it "is inherited, and gives a subclass's instances" do
          parent = model
          define_own(parent, name)
          child = model("Child", parent: parent)
          check(model("Grandchild", parent: child), name, input)
          calls.clear
          check(child, name, input)
          calls.clear
          check(parent, name, input)
        end

        it "is a subclass's own, and its parent keeps the model's" do
          parent = model
          child = model("Child", parent: parent)
          define_own(child, name)
          check(child, name, input)
          calls.clear
          call(parent, name, input)
          expect(calls).to be_empty

          extended = model("Extended", parent: parent)
          extended.extend(own(name))
          check(extended, name, input)
        end

        it "calls the parent's own with super" do
          parent = model
          define_own(parent, name)
          child = model("Child", parent: parent)
          define_own(child, name)
          results = Array.new(2) { call(child, name, input) }
          expect(calls).to eq([child] * 4)
          expect(results).to all(name.end_with?("to_h") ? eq({ id: 1 }) : be_an_instance_of(child))
        end
      end
    end

    it "keeps an own method that calls the model's by another name" do
      klass = model
      klass.singleton_class.class_eval do
        alias_method :model_validate, :validate
        define_method(:validate) { |input| [model_validate(input)] }
      end
      child = model("Child", parent: klass)
      child.singleton_class.class_eval do
        alias_method :parent_validate, :validate
        define_method(:validate) { |input| [parent_validate(input)] }
      end
      2.times { expect(klass.validate({ "id" => 1 })).to match([be_an_instance_of(klass)]) }
      2.times { expect(child.validate({ "id" => 1 })).to match([[be_an_instance_of(child)]]) }
    end

    it "does not mistake a test double on the parent for its own once the test is over" do
      parent = model
      parent.validate({ "id" => 1 })
      child = grandchild = nil
      RSpec::Mocks.with_temporary_scope do
        allow(parent).to receive(:validate).and_return(:double)
        child = model("Child", parent: parent) { Field(Integer, default: 2); attr_reader :level }
        grandchild = model("Grandchild", parent: child)
        expect([parent, child].map { |klass| klass.validate({ "id" => 1 }) }).to eq(%i[double double])
      end
      { grandchild => { id: 1, level: 2 }, child => { id: 1, level: 2 }, parent => { id: 1 } }.each do |klass, fields|
        2.times { expect(klass.validate({ "id" => 1 })).to be_an_instance_of(klass).and(have_attributes(fields)) }
      end
    end

    it "leaves one private that the class made private, for it and its subclasses" do
      klass = model do
        private_class_method :new
        def self.build(id) = new(id: id)
      end
      child = model("Child", parent: klass)
      [klass, child].each do |each|
        2.times { expect(each.build(1)).to be_an_instance_of(each).and(have_attributes(id: 1)) }
        expect { each.new(id: 1) }.to raise_error(NoMethodError, /private method .new. called/)
        expect(each.validate({ "id" => 1 })).to be_an_instance_of(each)
      end
    end

    it "leaves one undefined that the class undefined, for it and its subclasses" do
      klass = model { singleton_class.undef_method(:new) }
      [klass, model("Child", parent: klass)].each do |each|
        2.times { expect(each.validate({ "id" => 1 })).to be_an_instance_of(each) }
        expect(each).not_to respond_to(:new)
      end
    end

    it "builds validate! on validate, and validate_json! on validate_json" do
      klass = model do
        def self.validate(input) = input == "raw" ? super({ "id" => 0 }) : super
        def self.validate_json(source) = source == "raw" ? super('{"id":"x"}') : super
      end
      2.times do
        expect(klass.validate!("raw").id).to eq(0)
        expect { klass.validate_json!("raw") }.to raise_error(ValidationError)
        expect(klass.validate_json!('{"id":2}').id).to eq(2)
      end
    end

    it "keeps its arity and its result" do
      klass = model { def self.validate(input, by:) = [by, super(input)] }
      2.times { expect(klass.validate({ "id" => 1 }, by: "me")).to match(["me", be_an_instance_of(klass)]) }
      expect { klass.validate({ "id" => 1 }) }.to raise_error(ArgumentError, /missing keyword: :by/)
    end

    it "reads a nested class with the model's own methods" do
      inner = model("Inner") do
        def self.validate(_) = raise("called")
        def self.validate_attributes(_) = raise("called")
      end
      outer = dto("Outer") { Field(inner); attr_reader :inner }
      expect(outer.validate("inner" => { "id" => 1 }).inner).to be_an_instance_of(inner)
      expect(outer.validate_attributes({ inner: { id: 1 } }).inner).to be_an_instance_of(inner)
      expect(outer.validate_attributes_to_h({ inner: { id: 1 } })).to eq(inner: { id: 1 })
    end
  end
end

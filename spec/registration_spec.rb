# frozen_string_literal: true

RSpec.describe "Model declarations" do
  it "reads a compiled class's schema without the compilation lock" do
    klass = dto { Field(Integer); attr_reader :id }
    klass.__model_compile!
    allow(Model::Compilation::LOCK).to receive(:synchronize).and_raise("locked")
    expect(klass.schema[:fields].map { |field| field[:name] }).to eq([:id])
    expect(klass.validate("id" => 1).id).to eq(1)
  end

  it "makes Field available only after the include" do
    expect { Class.new { Field(Integer) } }.to raise_error(NoMethodError, /Field/)
  end

  it "rejects a bare include, prepend and extend" do
    expect { Class.new { include Model } }.to raise_error(ArgumentError, /Model\[\.\.\.\]/)
    expect { Class.new { prepend Model[] } }.to raise_error(ArgumentError, /not prepend/)
    expect { Object.new.extend(Model[]) }.to raise_error(ArgumentError, /not extend/)
    expect { Module.new { include Model[] } }.to raise_error(ArgumentError, /only be included in a class/)
  end

  it "checks configuration keys and values at the include line" do
    expect { Model[mode: :loose] }.to raise_error(ArgumentError, /mode: must be one of :lax, :strict/)
    expect { Model[unknown: :forbid] }.to raise_error(ArgumentError, /unknown Model configuration unknown:/)
  end

  it "defines no attr_* or method hook of its own: only core attaches a Field to a method" do
    klass = dto { Field(Integer); attr_reader :a }
    %i[attr attr_reader attr_writer attr_accessor].each { |name| expect(klass.method(name).owner).to equal(Module) }
    %i[method_added singleton_method_added].each { |name| expect(klass.method(name).owner.name).to start_with("Adornment::Core::") }
  end

  it "gives a Field to the first method defined after it, so a second name is a plain reader" do
    klass = dto { Field(Integer); attr_reader :a, :b }
    expect(klass.schema[:fields].map { |field| field[:name] }).to eq([:a])
    expect(klass.validate("a" => 1, "b" => 2).b).to be_nil
  end

  it "rejects a writer after a Field" do
    expect { dto { Field(Integer); attr_writer :a } }.to raise_error(Adornment::DefinitionError, /a reader, not a setter \(DTOs are immutable\)/)
  end

  it "rejects a Field followed by attr with no names when the class compiles" do
    klass = dto { Field(Integer); attr }
    expect { klass.validate({}) }.to raise_error(Model::DefinitionError, /no method after it/)
  end

  it "rejects an inherited field's reader defined again without a Field when the subclass compiles" do
    parent = dto("PlainParent") { Field(Integer); attr_reader :a }
    child = Class.new(parent) { attr_reader :a }
    expect { child.validate("a" => 1) }.to raise_error(Model::DefinitionError, /the inherited field a \(declared in PlainParent\) has a reader without a Field/)
    expect(parent.validate("a" => 1).a).to eq(1)
  end

  it "allows several readers when no Field is pending" do
    klass = dto { attr_reader :x, :y }
    expect(klass.instance_methods(false)).to include(:x, :y)
  end

  it "rejects a def, an alias and a reader with parameters" do
    expect { dto { Field(Integer); def a = 1 } }.to raise_error(Adornment::DefinitionError, /attr_reader :a`, not a def/)
    expect { dto { attr_reader :a; Field(Integer); alias_method :b, :a } }.to raise_error(Adornment::DefinitionError, /not a def/)
    expect { dto { Field(Integer); def a(x) = x } }.to raise_error(Adornment::DefinitionError) do |e|
      expect(e.cause).to be_a(Model::DefinitionError)
    end
  end

  it "rejects field names that replace methods DTOs need" do
    %i[class hash freeze to_h __model_init initialize initialize_copy initialize_dup initialize_clone].each do |name|
      expect { dto { Field(Integer); attr_reader name } }.to raise_error(Adornment::DefinitionError, /would replace a method/)
    end
  end

  it "accepts names that are Ruby keywords or generated locals" do
    klass = dto { %i[if end input errors seen v0].each { |n| Field(Integer); attr_reader n } }
    input = { "if" => 1, "end" => 2, "input" => 3, "errors" => 4, "seen" => 5, "v0" => 6 }
    expect(klass.validate(input).to_h).to eq(if: 1, end: 2, input: 3, errors: 4, seen: 5, v0: 6)
  end

  it "reports a Field with no reader at compile time" do
    klass = dto { Field(Integer); attr_reader :a; Field(String) }
    expect { klass.validate({}) }.to raise_error(Model::DefinitionError, /has no method after it.*declared at/m)
  end

  it "reports a second Field before a reader (core: not repeatable)" do
    expect { dto { Field(Integer); Field(String) } }.to raise_error(Adornment::DuplicateAnnotation)
  end

  it "rejects unsupported types" do
    expect { dto { Field(Hash); attr_reader :a } }.to raise_error(Model::DefinitionError, /unsupported field type Hash/)
  end

  it "rejects constraints the type does not take, and values of the wrong kind" do
    expect { dto { Field(String, gt: 1) } }.to raise_error(Model::DefinitionError, /gt: is not a constraint of String fields/)
    expect { dto { Field(Model::Boolean, in: [true]) } }.to raise_error(Model::DefinitionError, /allowed: none/)
    expect { dto { Field(Integer, gt: "1") } }.to raise_error(Model::DefinitionError, /gt: must be an Integer or a finite Float/)
    expect { dto { Field(Float, lt: Float::NAN) } }.to raise_error(Model::DefinitionError, /finite/)
    expect { dto { Field(String, min_length: -1) } }.to raise_error(Model::DefinitionError, /non-negative Integer/)
    expect { dto { Field(String, pattern: "a") } }.to raise_error(Model::DefinitionError, /a Regexp/)
    expect { dto { Field(String, in: []) } }.to raise_error(Model::DefinitionError, /non-empty/)
    expect { dto { Field(Integer, in: [1, "2"]) } }.to raise_error(Model::DefinitionError, /in: members must be Integer values, got "2"/)
  end

  it "rejects a Field after compilation" do
    klass = dto { Field(Integer); attr_reader :a }
    klass.validate("a" => 1)
    expect { klass.class_eval { Field(Integer); attr_reader :b } }.to raise_error(Adornment::DefinitionError, /already compiled/)
  end

  it "rejects a configuration include after compilation" do
    klass = dto { Field(Integer); attr_reader :a }
    klass.__model_compile!
    expect { klass.include(Model[mode: :strict]) }.to raise_error(Model::DefinitionError, /already compiled/)
  end

  it "rejects pending non-Field declarations at compile time (they would attach to generated methods)" do
    marker = Class.new { include Adornment::Annotation[] }
    stub_const("Marker", marker)
    klass = dto { include Adornment[Marker]; Field(Integer); attr_reader :a; Marker() }
    expect { klass.validate({}) }.to raise_error(Model::DefinitionError, /no method after it/)
  end
end

# A user namespace whose own List shadows Adornment::Model::List: in a class body, constant lookup
# checks the lexical scope first, so their List is what `List[...]` calls.
module ShadowingApp
  class List
    include Adornment::Model[]
  end

  module Nullables
    class Optional
      include Adornment::Model[]
    end
  end

  ShadowingStruct = Struct.new(:item)

  module Elsewhere
    List = ShadowingStruct # a List whose [] returns an object, not a type
  end
end

RSpec.describe "A namespace that shadows List or Optional" do
  it "points a model class called List at Adornment::Model::List" do
    expect do
      module ShadowingApp
        class Order
          include Adornment::Model[]
          Field List[String]
        end
      end
    end.to raise_error(Adornment::Model::DefinitionError,
                       "ShadowingApp::List[...]: a model class takes no arguments; for a list type, write " \
                       "Adornment::Model::List[...] (ShadowingApp::List shadows List in this namespace)")
  end

  it "points a model class called Optional at Adornment::Model::Optional" do
    expect do
      module ShadowingApp
        module Nullables
          class Order
            include Adornment::Model[]
            Field Optional[String]
          end
        end
      end
    end.to raise_error(Adornment::Model::DefinitionError,
                       "ShadowingApp::Nullables::Optional[...]: a model class takes no arguments; for a nullable type, write " \
                       "Adornment::Model::Optional[...] (ShadowingApp::Nullables::Optional shadows Optional in this namespace)")
  end

  it "points a value that is not a type at Adornment::Model::List, at the Field line" do
    line = __LINE__ + 6
    expect do
      module ShadowingApp
        module Elsewhere
          class Basket
            include Adornment::Model[]
            Field List[String]
          end
        end
      end
    end.to raise_error(Adornment::Model::DefinitionError,
                       /:#{line}: #<struct ShadowingApp::ShadowingStruct item=String> is not a type; write Adornment::Model::List\[\.\.\.\], Adornment::Model::Optional\[\.\.\.\], Adornment::Model::Map\[\.\.\.\] or Adornment::Model::Any/)
  end

  it "works with the full name" do
    module ShadowingApp
      class Cart
        include Adornment::Model[]
        Field Adornment::Model::List[String]
        attr_reader :items
      end
    end
    expect(ShadowingApp::Cart.validate("items" => ["a"]).items).to eq(["a"])
  end
end

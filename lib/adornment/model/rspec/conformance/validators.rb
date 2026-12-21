# frozen_string_literal: true

# Custom validators: `Validates(:field)` above `def self.x(value)`. They run after the built-in
# checks pass, return the value (possibly transformed) or Model.error(...), are inherited by field
# name, and a raising one gives a `validator_error` Failure.
# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: custom validators" do
    let!(:user) do
      dto("VUser", extra: :forbid) do
        Field(String, min_length: 1)
        attr_reader :name

        Field(Optional[Integer], default: 5)
        attr_reader :age

        Validates(:name)
        def self.normalize_name(value) = value.strip.empty? ? Adornment::Model.error("must not be blank") : value.strip

        Validates(:age)
        def self.check_age(value) = value == 13 ? Adornment::Model.error("unlucky", code: :unlucky) : value
      end
    end

    it "keeps the returned value, or reports the returned error at the field" do
      expect(user.validate("name" => "  Ada  ", "age" => 3).to_h).to eq(name: "Ada", age: 3)
      failure = user.validate("name" => "   ", "age" => 13)
      expect(error_list(failure)).to eq([[[:name], :custom], [[:age], :unlucky]])
      expect(failure.messages).to eq(["name: must not be blank", "age: unlucky"])
    end

    it "runs on a value from the input that passed every built-in check, nil included, never on a default" do
      calls = []
      klass = dto("Counted") do
        Field(Optional[Integer], gt: 0, default: 9)
        attr_reader :n

        Validates(:n)
        define_singleton_method(:record) { |value| (calls << value) && value }
      end
      klass.validate("n" => 0)      # gt fails
      klass.validate("n" => "x")    # type fails
      klass.validate({})            # missing: the default
      expect(calls).to eq([])       # not for a failed value, and not for the default
      klass.validate("n" => nil)    # a given nil of an Optional type
      expect(calls).to eq([nil])
      klass.validate("n" => "4")    # coerced first
      expect(calls).to eq([nil, 4])
    end

    it "runs several validators in order; the first error stops the chain" do
      calls = []
      klass = dto("Chain") do
        Field(String)
        attr_reader :s

        Validates(:s)
        define_singleton_method(:first) { |v| (calls << :first) && (v == "stop" ? Adornment::Model.error("stopped") : "#{v}1") }
        Validates(:s)
        define_singleton_method(:second) { |v| (calls << :second) && "#{v}2" }
      end
      expect(klass.validate("s" => "a").s).to eq("a12")
      calls.clear
      expect(error_list(klass.validate("s" => "stop"))).to eq([[[:s], :custom]])
      expect(calls).to eq([:first])
    end

    it "validates several fields with one method, and several methods per field" do
      klass = dto("Pair") do
        Field(Integer)
        attr_reader :a

        Field(Integer)
        attr_reader :b

        Validates(:a, :b)
        def self.positive(value) = value.positive? ? value : Adornment::Model.error("must be positive")
      end
      expect(error_list(klass.validate("a" => -1, "b" => -2))).to eq([[[:a], :custom], [[:b], :custom]])
      expect(klass.schema[:fields].map { |f| f[:validators] }).to eq([[:positive], [:positive]])
    end

    describe "a validator that raises" do
      # An exception whose own methods raise: none of them is called.
      let(:hostile) do
        Class.new(StandardError) do
          %i[message to_s inspect full_message backtrace class].each { |n| define_method(n) { |*| raise "#{n} called" } }
        end
      end

      it "gives a validator_error Failure naming the method and the exception class, not its message" do
        stub_const("HostileError", hostile)
        [ArgumentError.new("secret detail"), HostileError.new, SystemStackError.new, Exception.new, NotImplementedError.new].each do |exception|
          klass = dto("Raiser") do
            Field(Integer)
            attr_reader :n

            Validates(:n)
            define_singleton_method(:explode) { |_| raise exception }
          end
          result = klass.validate("n" => 1)
          expect(error_list(result)).to eq([[[:n], :validator_error]])
          expect(result.messages.first).to eq("n: Validator explode raised #{Module.instance_method(:name).bind_call(Kernel.instance_method(:class).bind_call(exception))}")
          expect(result.messages.first).not_to include("secret")
          expect { klass.validate!("n" => 1) }.to raise_error(Adornment::Model::ValidationError)
        end
      end

      it "includes a validator that breaks its own contract: a bad Model.error, a frozen value mutated" do
        klass = dto("Contract") do
          Field(String)
          attr_reader :s

          Validates(:s)
          def self.bad(value) = value == "e" ? Adornment::Model.error(:not_a_string) : (value << "!")
        end
        input = { "s" => +"mutable" }
        expect(error_list(klass.validate(input))).to eq([[[:s], :validator_error]]) # FrozenError: it got a frozen copy
        expect(input["s"]).to eq("mutable")
        expect(input["s"]).not_to be_frozen
        expect(error_list(klass.validate("s" => "e"))).to eq([[[:s], :validator_error]])
      end

      it "lets what stops a process through: signals and exit" do
        klass = dto("Stopper") do
          Field(Integer)
          attr_reader :n

          Validates(:n)
          def self.stop(value) = value == 1 ? raise(Interrupt) : exit(3)
        end
        expect { klass.validate("n" => 1) }.to raise_error(Interrupt)
        expect { klass.validate("n" => 2) }.to raise_error(SystemExit)
      end
    end

    it "deep-freezes what it keeps" do
      klass = dto("Freezer") do
        Field(List[String])
        attr_reader :list

        Validates(:list)
        def self.grow(value) = value + [+"new"]
      end
      result = klass.validate("list" => %w[a])
      expect(result.list).to eq(%w[a new])
      expect(result.list).to be_frozen
      expect(result.list.last).to be_frozen
    end

    it "validates nested DTOs and lists after their own checks" do
      seen = []
      inner = dto("VInner") { Field(Integer); attr_reader :v }
      outer = dto("VOuter") do
        Field(VInner)
        attr_reader :inner

        Field(List[VInner], default: [])
        attr_reader :items

        Validates(:inner, :items)
        define_singleton_method(:look) { |value| (seen << value) && value }
      end
      outer.validate("inner" => { "v" => "x" }, "items" => [{ "v" => 1 }])
      expect(seen.size).to eq(1) # items only: inner failed
      expect(seen.first).to all(be_an_instance_of(inner))
      expect(seen.first).to be_frozen
    end

    it "may be private" do
      klass = dto("Private") do
        Field(Integer)
        attr_reader :n

        Validates(:n)
        def self.hidden(value) = value + 1
        private_class_method :hidden
      end
      expect(klass.validate("n" => 1).n).to eq(2)
    end

    it "runs for validate_json too" do
      expect(user.validate_json('{"name":" Ada "}').name).to eq("Ada")
      expect(error_list(user.validate_json('{"name":" "}'))).to eq([[[:name], :custom]])
    end

    describe "inheritance" do
      def child(parent, name, &body)
        klass = Class.new(parent)
        stub_const(name, klass)
        klass.class_eval(&body) if body
        klass
      end

      it "inherits validators by field name, also for a redeclared field" do
        sub = child(user, "VSub") do
          Field(String, max_length: 10)
          attr_reader :name
        end
        expect(sub.validate("name" => " Bo ").name).to eq("Bo")
        expect(sub.schema[:fields].map { |f| f[:validators] }).to eq([[:normalize_name], [:check_age]])
      end

      it "replaces one when a child redefines its method; the parent keeps its own" do
        sub = child(user, "VLoud") do
          def self.normalize_name(value) = value.upcase
        end
        expect(sub.validate("name" => " ada ").name).to eq(" ADA ")
        expect(user.validate("name" => " ada ").name).to eq("ada")
      end

      it "lets a child's Validates on the same method change its fields, and add its own" do
        sub = child(user, "VMore") do
          Field(String, default: "x")
          attr_reader :nick

          Validates(:nick)
          def self.normalize_name(value) = value.strip

          Validates(:age)
          def self.small(value) = value < 100 ? value : Adornment::Model.error("too big")
        end
        expect(sub.schema[:fields].to_h { |f| [f[:name], f[:validators]] }).to eq(name: nil, age: %i[check_age small], nick: [:normalize_name])
        expect(sub.validate("name" => "  ", "nick" => " n ", "age" => 200).then { |r| error_list(r) }).to eq([[[:age], :custom]])
        expect(sub.validate("name" => "  ", "nick" => " n ").to_h).to eq(name: "  ", age: 5, nick: "n")
      end
    end

    describe "definition errors" do
      it "rejects validators of fields the class does not have, when it compiles" do
        klass = dto("NoSuch") { Field(Integer); attr_reader :n; Validates(:m); def self.x(value) = value }
        expect { klass.validate({}) }.to raise_error(Adornment::Model::DefinitionError, /Validates\(:m\) above x: NoSuch has no field m/)
      end

      it "rejects a method that does not take one argument, an instance method, and bad names" do
        expect { dto { Field(Integer); attr_reader :n; Validates(:n); def self.x = 1 } }.to raise_error(Adornment::DefinitionError, /one argument/)
        expect { dto { Field(Integer); attr_reader :n; Validates(:n); def self.x(a, b) = a } }.to raise_error(Adornment::DefinitionError, /one argument/)
        expect { dto { Field(Integer); attr_reader :n; Validates(:n); def x(value) = value } }.to raise_error(Adornment::InvalidTarget, /cannot annotate instance methods/)
        expect { dto { Validates() } }.to raise_error(Adornment::Model::DefinitionError, /at least one field/)
        expect { dto { Validates("n") } }.to raise_error(Adornment::Model::DefinitionError, /Symbols/)
        expect { dto { Field(Integer); attr_reader :n; Validates(:n); def self.ok(value, extra = nil) = value } }.not_to raise_error
      end

      it "rejects a validator added after compilation, and a child's redefinition with the wrong arity" do
        user.validate({})
        expect { user.class_eval { Validates(:name); def self.late(value) = value } }.to raise_error(Adornment::DefinitionError, /already compiled/)
        sub = Class.new(user) { def self.normalize_name = "x" }
        expect { sub.validate({}) }.to raise_error(Adornment::Model::DefinitionError, /normalize_name: a validator takes the value/)
      end
    end
  end
end

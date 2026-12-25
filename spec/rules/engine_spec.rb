# frozen_string_literal: true

# What is the rules engine's own: the methods it generates, what is printed into them, what a call
# allocates, and classes of other engines around and inside its own. What it validates is the
# conformance suite's.
RSpec.describe "Rules engine: generated methods" do
  include ModelHelpers

  def rules(name = "TestDTO", **config, &) = dto(name, engine: :rules, **config, &)
  def generated(klass) = Model::Engines::Rules::Compiler.generated(klass)

  describe "when they are generated" do
    let(:klass) { rules("User") { Field(Integer); attr_reader :user_id }.__model_compile! }

    it "generates the class's own key style when it compiles, the rest on the first call, once" do
      expect(generated(klass).keys).to eq(%i[__model_validate_str __model_json_str])
      expect(klass.__model_source).to equal(generated(klass)[:__model_validate_str])

      expect(klass.new(user_id: 1).user_id).to eq(1)
      expect(generated(klass).keys.last).to eq(:__model_validate_sym)
      expect(klass.validate_to_h("user_id" => 1)).to eq(user_id: 1)
      expect(klass.cased(:camel).validate_to_wire("user_id" => 1)).to eq("userId" => 1)
      all = generated(klass)
      expect(all.keys).to eq(%i[__model_validate_str __model_json_str __model_validate_sym __model_validate_to_h_str
                                __model_validate_str_camel __model_json_str_camel __model_validate_to_wire_camel])

      klass.new(user_id: 1)
      klass.validate_to_h("user_id" => 1)
      klass.cased(:camel).validate_to_wire("user_id" => 1)
      expect(generated(klass)).to equal(all)
    end

    it "generates a Symbol class's own style first" do
      symbols = rules(keys: :symbol) { Field(Integer); attr_reader :a }.__model_compile!
      expect(generated(symbols).keys).to eq(%i[__model_validate_sym __model_json_sym])
    end

    it "generates everything a request may call at boot, when asked to" do
      klass.__model_compile_to_h!
      Model::Compilation.compile_keys(klass)
      all = generated(klass)
      klass.validate_to_h("user_id" => 1)
      klass.new(user_id: 1)
      expect(generated(klass)).to equal(all)
    end

    it "generates a method once when threads call it at the same time" do
      klass
      results = Array.new(8) { |i| Thread.new { klass.new(user_id: i).user_id } }.map(&:value)
      expect(results).to eq([*0..7])
      expect(generated(klass).keys.count(:__model_validate_sym)).to eq(1)
    end

    it "gives a subclass its own methods" do
      child = Class.new(klass) { Field(String); attr_reader :name }
      stub_const("Child", child)
      expect(child.validate("user_id" => 1, "name" => "a").to_h).to eq(user_id: 1, name: "a")
      expect(klass.validate("user_id" => 1)).to be_instance_of(klass)
      expect(generated(child)[:__model_validate_str]).to include('hash["name"]')
      expect(generated(klass)[:__model_validate_str]).not_to include("name")
    end
  end

  describe "what is printed into them" do
    boom = %("; raise "boom"; ")

    it "holds no declared value but finite numbers: the rest stays data" do
      klass = rules do
        def self.name = "X\nraise 'boom'"
        def self.inspect = "Y\"; raise 'boom'"

        Field(Integer, gt: 41)
        attr_reader :n

        Field(String, pattern: Regexp.new("#{Regexp.escape(boom)}|\\Ax\\z"), default: "x")
        attr_reader :s

        Field(String, in: [boom, "\#{raise 'boom'}"], default: boom)
        attr_reader :t

        Field(Symbol, in: [:"a\"; raise 'boom'"], default: :"a\"; raise 'boom'")
        attr_reader :u
      end
      expect(klass.validate("n" => 42).to_h).to eq(n: 42, s: "x", t: boom, u: :"a\"; raise 'boom'")
      expect(codes(klass.validate("n" => 41, "s" => "y", "t" => "z", "u" => :b)))
        .to eq([:n] => :greater_than, [:s] => :string_pattern_mismatch, [:t] => :literal_error, [:u] => :literal_error)
      klass.validate_to_h("n" => 42)
      klass.cased(:camel).validate_to_wire("n" => 42)
      expect(generated(klass).values.join).to include("41")
      expect(generated(klass).values.join).not_to include("boom")
    end

    it "prints no name or key that is not an identifier, whatever the IR says" do
      klass = rules { Field(Integer); attr_reader :a }.__model_compile!
      field = klass.schema[:fields][0]
      %i[__model_validate_str __model_validate_sym __model_validate_to_h_str __model_validate_attributes __model_validate_attributes_to_h].each do |method|
        entry = Model::Engines::Rules::Entry.fetch(method)
        ir = { **klass.schema, fields: [{ **field, name: :"a\"; raise 'boom'" }] }
        expect { Model::Engines::Rules::Compiler.new(klass, ir, entry).source }.to raise_error(Model::DefinitionError, /is not an identifier/), method.to_s
      end
    end

    it "refuses to print a number whose inspect was redefined, before it sets anything on the class" do
      klass = rules { Field(Float, gt: 1.5); attr_reader :f }
      # RSpec cannot stub methods of flonums: redefine Float#inspect, and restore it.
      Float.alias_method(:__spec_inspect, :inspect)
      begin
        Float.define_method(:inspect) { "1.5; raise 'boom'" }
        expect { klass.__model_compile! }.to raise_error(Model::DefinitionError, /inspect printed something that is not a literal/)
      ensure
        Float.alias_method(:inspect, :__spec_inspect)
        Float.remove_method(:__spec_inspect)
      end
      expect(%i[MODEL_VALIDATE_STR MODEL_REJECTED].any? { |name| klass.const_defined?(name, false) }).to be(false)
    end
  end

  describe "the constants they refer to" do
    it "are looked up below no singleton class, where Ruby caches none for all callers" do
      klass = rules { Field(Integer); attr_reader :a }
      Model::Engines::Rules::Compiler.evaluate(klass, "def self.nesting = ::Module.nesting", [], "nesting")
      expect(klass.nesting.first).to equal(klass)
      expect(klass.nesting.select(&:singleton_class?)).to eq([])
    end

    def taken(klass, name)
      klass.const_set(name, 1)
      raise_error(Model::DefinitionError, /defines #{name}; DTO classes reserve constants starting with MODEL_/)
    end

    it "are private constants of the class, and reserved" do
      expect { rules { Field(Integer); attr_reader :a }.__model_compile!::MODEL_VALIDATE_STR }.to raise_error(NameError, /private constant/)
      %i[MODEL_VALIDATE_STR MODEL_REJECTED MODEL_JSON_STR_MISSING].each do |name|
        klass = rules { Field(Integer); attr_reader :a }
        expect { klass.__model_compile! }.to taken(klass, name)
      end
    end

    it "are reserved for the methods generated later too" do
      klass = rules { Field(Integer); attr_reader :a }.__model_compile!
      expect { klass.new(a: 1) }.to taken(klass, :MODEL_VALIDATE_SYM)
      expect { klass.validate_to_h("a" => 1) }.to taken(klass, :MODEL_VALIDATE_TO_H_STR)
      expect { klass.cased(:camel) }.to taken(klass, :MODEL_VALIDATE_STR_CAMEL)
      expect(klass.validate("a" => 1).a).to eq(1)
    end
  end

  describe "what a call allocates" do
    let!(:line) { rules("Line") { Field(String); attr_reader :sku; Field(Integer, gt: 0); attr_reader :qty } }
    let!(:order) do
      rules("Order") do
        Field(Integer, gt: 0)
        attr_reader :id

        Field(Line)
        attr_reader :first

        Field(List[Line])
        attr_reader :lines
      end
    end
    let(:item) { { "sku" => "a", "qty" => 1 } }

    it "is the instances and the list for valid input, the Hashes and the list for validate_to_h" do
      input = { "id" => 1, "first" => item, "lines" => [item, item, item] }
      expect(allocations { line.validate(item) }).to eq(1)
      expect(allocations { order.validate(input) }).to eq(6)
      expect(allocations { order.validate_to_h(input) }).to eq(6)
    end

    it "is one copy more for a mutable String, list or map, and none for a frozen one" do
      klass = rules { Field(String); attr_reader :s; Field(List[Integer]); attr_reader :l; Field(Map[String, Integer]); attr_reader :m }
      frozen = { "s" => "a", "l" => [1].freeze, "m" => { "k" => 1 }.freeze }
      expect(allocations { klass.validate(frozen) }).to eq(1)
      expect(allocations { klass.validate("s" => +"a", "l" => [1], "m" => { "k" => 1 }) } - allocations { { "s" => +"a", "l" => [1], "m" => { "k" => 1 } } }).to eq(4)
    end

    it "is the errors and the Failure for one bad value" do
      expect(allocations { line.validate("sku" => "a", "qty" => 0) } - allocations { { "sku" => "a", "qty" => 0 } }).to eq(2)
    end

    # The same two for the nested class, and two for its Failure in the class around it: the error node
    # and what carries it out of the condition.
    it "is two more objects for the failure of a nested class" do
      holder = rules("Holder") { Field(Line); attr_reader :line }
      input = { "line" => { "sku" => "a", "qty" => 0 } }
      expect(allocations { holder.validate(input) }).to eq(2 + 4)
      expect(holder.validate(input).errors.map { |error| [error.path, error.code] }).to eq([[%i[line qty], :greater_than]])
    end
  end

  # A value that passes the condition of its field is not given to its rule (FastCheck).
  describe "the values a generated method reads without their rule" do
    let!(:leaf) { rules("Leaf") { Field(Integer); attr_reader :n } }
    let(:tree) { rules("Tree") { Field(Leaf); attr_reader :leaf; Field(List[Leaf], min_items: 1); attr_reader :leaves } }

    it "are a nested class's Hash, which the class's own method reads" do
      expect(tree.__model_source).to include(
        "elsif !(::Hash === v_leaf && !(MODEL_FAILURE === (v_leaf = MODEL_VALIDATE_STR[0].klass.__model_validate_str(v_leaf)) " \
        "&& (v_leaf = MODEL_VALIDATE_STR[0].refused(v_leaf))))\n"
      )
      one = leaf.new(n: 1)
      expect(tree.validate("leaf" => one, "leaves" => [one]).leaf).to equal(one)
      expect(error_list(tree.validate("leaf" => nil, "leaves" => [one]))).to eq([[[:leaf], :model_type]])
      expect(error_list(tree.validate("leaf" => { "n" => "x" }, "leaves" => [one]))).to eq([[%i[leaf n], :int_parsing]])
    end

    it "are a plain Array of a class within its sizes, which the class's method for lists reads" do
      expect(tree.__model_source).to include(
        "elsif !((array = ::Array) === v_leaves && v_leaves.instance_of?(array) && v_leaves.size >= 1 && !(MODEL_REJECTED === " \
        "(v_leaves = MODEL_VALIDATE_STR[1].item.klass.__model_validate_str_list(v_leaves, MODEL_VALIDATE_STR[1].path))))\n"
      )
      listed = Class.new(Array)
      one = leaf.new(n: 1)
      expect(tree.validate("leaf" => one, "leaves" => listed.new([one, { "n" => 2 }])).leaves.map(&:n)).to eq([1, 2])
      expect(error_list(tree.validate("leaf" => one, "leaves" => []))).to eq([[[:leaves], :too_short]])
      expect(error_list(tree.validate("leaf" => one, "leaves" => [{ "n" => 1 }, 5]))).to eq([[[:leaves, 1], :model_type]])
    end

    # A pattern in the condition would be matched again by the rule for a text that fails it: twice the
    # time, and twice the timeout for a hostile one. It has a branch of its own.
    it "are a text with a pattern, of which the rule is asked only that; what it refuses is not copied" do
      klass = rules("Asked") { Field(String, pattern: /\Aa/, max_length: 3); attr_reader :s; Field(Integer, in: [1, 2]); attr_reader :n }
      expect(klass.__model_source).to include(<<~RUBY.gsub(/^/, "  "))
        elsif (refused = MODEL_VALIDATE_STR[0].mismatch(v_s))
          errors = refused.add_to(errors)
        else
          v_s = (v_s.frozen? ? v_s : v_s.dup.freeze)
        end
      RUBY
      expect(klass.__model_source).to include("elsif !(::Integer === v_n && MODEL_VALIDATE_STR[1].one_of?(v_n))\n")
      expect(klass.validate("s" => +"ab", "n" => 2).s).to eq("ab").and be_frozen
      expect(error_list(klass.validate("s" => "b", "n" => 3))).to eq([[[:s], :string_pattern_mismatch], [[:n], :literal_error]])
      expect(error_list(klass.validate("s" => "abcd", "n" => "2"))).to eq([[[:s], :string_too_long]])
      refused = allocations { klass.validate("s" => +"b", "n" => 1) } - allocations { { "s" => +"b", "n" => 1 } }
      expect(refused).to eq(2) # the errors and the Failure: no copy of the text
    end

    # `list[i]` is nil for a nil item and past the end: the index tells which.
    it "are the items of a list, the nil ones too where an item may be nil" do
      klass = rules("Maybe") { Field(List[Integer]); attr_reader :all; Field(List[Optional[Integer], gt: 0]); attr_reader :some }
      expect(klass.__model_source).to include("(i = 0; i += 1 while (x = v_all[i]; ::Integer === x); i == v_all.size)")
      expect(klass.__model_source).to include("(i = 0; i += 1 while (x = v_some[i]; nil.equal?(x) ? i < v_some.size : ::Integer === x && x > 0); i == v_some.size)")
      expect(klass.validate("all" => [1], "some" => [nil, 2, nil]).some).to eq([nil, 2, nil]).and be_frozen
      expect(error_list(klass.validate("all" => [1, nil], "some" => [nil, 0]))).to eq([[[:all, 1], :int_type], [[:some, 1], :greater_than]])
    end
  end

  # A default factory and a custom validator are the app's own code, and may hold the input's objects.
  describe "what it stores is what it checked" do
    let(:ids) { [1] }
    let(:sizes) { { "a" => 1 } }
    let(:name) { +"abc" }
    let(:change) { -> { (ids << "bad") && (sizes["b"] = "bad") && (name << "\xFF") } }

    # Validates with a class that reads a list, a map and a String before the field whose code changes them.
    def expect_unchanged(&last)
      klass = rules("Changed") do
        Field(List[Integer, gt: 0])
        attr_reader :ids

        Field(Map[String, Integer])
        attr_reader :sizes

        Field(String, max_length: 3)
        attr_reader :name

        class_eval(&last)
      end
      result = klass.validate("ids" => ids, "sizes" => sizes, "name" => name, "last" => { "n" => 1 })
      expect([ids.last, sizes["b"], name.bytesize]).to eq(["bad", "bad", 4]) # the code ran
      expect([result.ids, result.sizes, result.name]).to eq([[1], { "a" => 1 }, "abc"])
    end

    it "when a default factory changes the input" do
      change = self.change
      expect_unchanged { Field(Integer, default: -> { change.call && 1 }); attr_reader :other }
    end

    it "when a custom validator of a nested class does" do
      change = self.change
      nested = rules("Inner") { Field(Integer); attr_reader :n; Validates(:n); define_singleton_method(:check) { |n| change.call && n } }
      expect_unchanged { Field(nested); attr_reader :last }
    end

    it "when an item's validator changes the list it is in" do
      list = [1, 2]
      klass = rules do
        Field(List[Integer, validate: :check])
        attr_reader :ids

        define_singleton_method(:check) { |n| (list[0] = "bad") && n }
      end
      expect(klass.validate("ids" => list).ids).to eq([1, 2])
      expect(list).to eq(["bad", 2])
    end
  end

  describe "with classes of another engine" do
    %i[codegen plain].each do |other|
      it "reads a #{other} class inside its own, and the other way round" do
        { rules: other, other => :rules }.each do |outer, inner|
          dto("Inner", engine: inner) { Field(Integer, gt: 0); attr_reader :n }
          klass = dto("Outer", engine: outer) do
            Field(Inner)
            attr_reader :one

            Field(List[Inner])
            attr_reader :many

            Field(Map[String, Inner])
            attr_reader :named
          end
          good = { "one" => { "n" => 1 }, "many" => [{ "n" => "2" }], "named" => { "x" => { "n" => 3 } } }
          expect(klass.validate(good).to_h).to eq(one: { n: 1 }, many: [{ n: 2 }], named: { "x" => { n: 3 } })
          expect(klass.validate_to_h(good)).to eq(one: { n: 1 }, many: [{ n: 2 }], named: { "x" => { n: 3 } })
          bad = { "one" => { "n" => 0 }, "many" => [{ "n" => 1 }, { "n" => 0 }], "named" => { "x" => {} } }
          expect(error_list(klass.validate(bad))).to eq([[[:one, :n], :greater_than], [[:many, 1, :n], :greater_than], [[:named, "x", :n], :missing]])
          expect(klass.validate_to_h(bad)).to eq(klass.validate(bad))
        end
      end

      it "counts the depth of a cycle through a #{other} class" do
        branch = dto("Branch", engine: :rules, max_depth: 4)
        leaf = dto("Leaf", engine: other, max_depth: 4)
        branch.class_eval { Field(List[Leaf], default: []); attr_reader :leaves }
        leaf.class_eval { Field(Optional[Branch], default: nil); attr_reader :branch }
        deep = ->(n) { n.zero? ? {} : { "leaves" => [{ "branch" => deep.(n - 1) }] } }
        expect(branch.validate(deep.(2))).to be_a(branch)
        expect(error_list(branch.validate(deep.(3)))).to eq([[[:leaves, 0, :branch, :leaves, 0, :branch, :leaves, 0], :depth_exceeded]])
      end
    end
  end

  # The methods that read application objects. What they give is the conformance suite's.
  describe "validate_attributes, validate_attributes_to_h and a casing's validate_attributes_to_wire" do
    let!(:leaf) { rules("AttrLeaf") { Field(Integer); attr_reader :n } }
    let(:tree) { rules("AttrTree") { Field(List[AttrLeaf]); attr_reader :leaves; Field(Any, default: nil); attr_reader :any } }
    let(:node) { Struct.new(:n) }
    let(:row) { Struct.new(:leaves, :any).new([node.new(1), { n: 2 }], 3) }

    it "are generated on their first call, each on its own, once" do
      expect(tree.validate_attributes(row).to_h).to eq(leaves: [{ n: 1 }, { n: 2 }], any: 3)
      expect(generated(tree).keys).to eq(%i[__model_validate_str __model_json_str __model_validate_attributes])
      expect(tree.validate_attributes_to_h(row)).to eq(leaves: [{ n: 1 }, { n: 2 }], any: 3)
      expect(tree.cased(:camel).validate_attributes_to_wire(row)).to eq("leaves" => [{ "n" => 1 }, { "n" => 2 }], "any" => 3)
      all = generated(tree)
      expect(all.keys).to eq(%i[__model_validate_str __model_json_str __model_validate_attributes __model_validate_attributes_to_h
                                __model_validate_str_camel __model_json_str_camel __model_validate_attributes_to_wire_camel])
      expect(generated(leaf).keys).to eq(all.keys)

      tree.validate_attributes(row)
      tree.validate_attributes_to_h(row)
      tree.cased(:camel).validate_attributes_to_wire(row)
      expect(generated(tree)).to equal(all)
    end

    it "are generated once when threads call them at the same time" do
      tree.__model_compile!
      allow(Model::Engines::Rules::Compiler).to receive(:evaluate).and_call_original
      gate = Queue.new
      threads = Array.new(8) { Thread.new { gate.pop && [tree.validate_attributes(row).to_h, tree.validate_attributes_to_h(row)] } }
      8.times { gate << true }
      expect(threads.flat_map(&:value).uniq).to eq([{ leaves: [{ n: 1 }, { n: 2 }], any: 3 }])
      %i[__model_validate_attributes __model_validate_attributes_to_h __model_validate_attributes_list __model_validate_attributes_to_h_list].each do |name|
        expect(Model::Engines::Rules::Compiler).to have_received(:evaluate).with(anything, anything, anything, name).exactly(name.end_with?("list") ? 1 : 2).times
      end
    end

    it "leave nothing to generate once compiled at boot, where a field is dumped after its validation too" do
      tree
      klass = rules("AttrBoot") do
        Field(AttrTree)
        attr_reader :tree

        Field(List[AttrLeaf])
        attr_reader :leaves

        Field(AnyOf[Integer, AttrLeaf])
        attr_reader :either

        Validates(:leaves)
        define_singleton_method(:check) { |leaves| leaves }
      end
      expect(klass.__model_compile_attributes!).to equal(klass)
      variant = klass.cased(:camel)
      expect(variant.compile_attributes!).to equal(variant)
      expect(Model::Engines::Rules::Compiler).not_to receive(:evaluate)
      expect(Model::Compilation::LOCK).not_to receive(:synchronize)
      input = { tree: row, leaves: [node.new(4)], either: { "n" => 5 } }
      expected = { tree: { leaves: [{ n: 1 }, { n: 2 }], any: 3 }, leaves: [{ n: 4 }], either: { n: 5 } }
      expect([klass.validate_attributes(input).to_h, klass.validate_attributes_to_h(input)]).to eq([expected] * 2)
      expect(variant.validate_attributes_to_wire(input)["leaves"]).to eq([{ "n" => 4 }])
    end

    it "are a subclass's own" do
      child = Class.new(leaf) { Field(Integer, default: 0); attr_reader :m }
      stub_const("AttrChild", child)
      input = { n: 1, m: 2 }
      expect(leaf.validate_attributes_to_h(input)).to eq(n: 1)
      expect(child.validate_attributes_to_h(input)).to eq(n: 1, m: 2)
      expect(leaf.validate_attributes(child.validate_attributes(input))).to be_instance_of(child)
    end

    it "have names, keys and finite numbers printed into them, nothing else" do
      boom = %("; raise "boom"; ")
      klass = rules do
        Field(Integer, gt: 41, key: "the-n")
        attr_reader :n

        Field(String, in: [boom], default: boom)
        attr_reader :s
      end
      expect(klass.validate_attributes({ n: 42 }).to_h).to eq(n: 42, s: boom)
      expect(klass.validate_attributes_to_h({ "the-n" => 41, s: "x" }).errors.map { |e| [e.path, e.code] })
        .to eq([[[:"the-n"], :greater_than], [[:s], :literal_error]])
      source = generated(klass).values_at(:__model_validate_attributes, :__model_validate_attributes_to_h).join
      expect(source).to include("41", '"the-n"').and not_include_boom
    end

    def not_include_boom = satisfy("not print a declared value") { |source| !source.include?("boom") }

    it "keep their constants reserved" do
      { __model_validate_attributes: :MODEL_VALIDATE_ATTRIBUTES, __model_validate_attributes_to_h: :MODEL_VALIDATE_ATTRIBUTES_TO_H_ROOT }.each do |method, name|
        klass = rules { Field(Integer); attr_reader :a }.__model_compile!
        klass.const_set(name, 1)
        expect { klass.public_send(method, { a: 1 }) }.to raise_error(Model::DefinitionError, /defines #{name}; DTO classes reserve/)
        expect(klass.validate("a" => 1).a).to eq(1)
      end
    end

    it "allocate the result alone: from an object, a Hash, and a list that is an association" do
      order = rules("AttrOrder") { Field(String); attr_reader :name; Field(List[AttrLeaf]); attr_reader :leaves }
      shape = Struct.new(:name, :leaves)
      nodes = Array.new(3) { node.new(1) }
      inputs = [shape.new("a", nodes), shape.new("a", Struct.new(:to_ary).new(nodes)),
                { name: "a", leaves: [{ n: 1 }, { n: 2 }, { n: 3 }] }, { "name" => "a", "leaves" => [{ "n" => 1 }, { "n" => 2 }, { "n" => 3 }] }]
      inputs.each do |input|
        expect(allocations { order.validate_attributes_to_h(input) }).to eq(1 + 3 + 1) # the Hashes and the list
        expect(allocations { order.validate_attributes(input) }).to eq(1 + 3 + 1) # the instances and the list
      end
      order.cased(:camel).then { |camel| expect(allocations { camel.validate_attributes_to_wire(inputs[0]) }).to eq(1 + 3 + 1) }
    end

    it "call every reader, and an association's to_ary, once" do
      calls = Hash.new(0)
      counted = ->(**values) { Class.new { values.each { |name, value| define_method(name) { (calls[name] += 1) && value } } }.new }
      input = counted.(leaves: counted.(to_ary: [counted.(n: 1), counted.(n: "2")]), any: nil)
      expect(tree.validate_attributes_to_h(input)).to eq(leaves: [{ n: 1 }, { n: 2 }], any: nil)
      expect(calls).to eq(leaves: 1, to_ary: 1, n: 2, any: 1)
    end

    it "read lists nested max_depth: 256 deep in a Fiber's small stack" do
      deep = rules("AttrDeep", max_depth: 256) { Field(List[AttrDeep], default: []); attr_reader :kids }
      shape = Struct.new(:kids)
      wraps = { objects: ->(kid) { shape.new([kid]) }, associations: ->(kid) { shape.new(Struct.new(:to_ary).new([kid])) }, Hashes: ->(kid) { { kids: [kid] } } }
      wraps.each do |name, wrap|
        input = 256.times.reduce(shape.new([])) { |kid, _| wrap.(kid) }
        expect(Fiber.new { deep.validate_attributes(input) }.resume).to be_an_instance_of(deep), name.to_s
        expect(Fiber.new { deep.validate_attributes_to_h(input) }.resume).to be_an_instance_of(Hash), name.to_s
        expect(Fiber.new { deep.validate_attributes(wrap.(input)).errors.map(&:code) }.resume).to eq([:depth_exceeded]), name.to_s
      end
    end

    %i[codegen plain].each do |other|
      it "read a #{other} class inside its own, and the other way round" do
        { rules: other, other => :rules }.each do |outer, inner|
          dto("Inner", engine: inner) { Field(Integer, gt: 0); attr_reader :n }
          klass = dto("Outer", engine: outer) do
            Field(Optional[Inner], default: nil)
            attr_reader :one

            Field(List[Inner])
            attr_reader :many

            Field(Map[String, Inner], default: {})
            attr_reader :named
          end
          input = { one: node.new(1), many: [node.new("2"), Inner.new(n: 3)], named: { "x" => node.new(4) } }
          expected = { one: { n: 1 }, many: [{ n: 2 }, { n: 3 }], named: { "x" => { n: 4 } } }
          expect(klass.validate_attributes(input).to_h).to eq(expected)
          expect(klass.validate_attributes_to_h(input)).to eq(expected)
          expect(klass.cased(:camel).validate_attributes_to_wire(input)).to eq(klass.cased(:camel).to_wire(klass.validate_attributes(input)))
          bad = { one: node.new(0), many: [node.new(1), 5], named: { "x" => Object.new } }
          errors = [[[:one, :n], :greater_than], [[:many, 1], :model_type], [[:named, "x", :n], :missing]]
          expect(error_list(klass.validate_attributes(bad))).to eq(errors)
          expect(error_list(klass.validate_attributes_to_h(bad))).to eq(errors)
        end
      end
    end
  end

  # Each level is a frame of the method and one of each rule on the way (README, "max_depth:").
  it "reads a class in a map 256 levels deep in a Fiber's stack, and in a list of maps 190" do
    in_map = rules("DeepInMap", max_depth: 256) { Field(Map[String, DeepInMap], default: {}); attr_reader :inner }
    in_maps = rules("DeepInMaps", max_depth: 256) { Field(List[Map[String, DeepInMaps]], default: []); attr_reader :inner }
    { in_map => [256, ->(inner) { { "k" => inner } }], in_maps => [190, ->(inner) { [{ "k" => inner }] }] }.each do |model, (levels, wrap)|
      input = levels.times.reduce({}) { |inner, _| { "inner" => wrap.(inner) } }
      expect(Fiber.new { model.validate(input) }.resume).to be_an_instance_of(model), model.name
    end
  end
end

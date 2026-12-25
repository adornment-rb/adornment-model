# frozen_string_literal: true

require "json"

# In Adornment::Model lexically, so class bodies written as blocks resolve the type names.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: names outside Ruby (key:)" do
    let(:hours) { dto("NamedHours") { Field(String, key: "opens-at"); attr_reader :opens_at } }
    let(:office) do
      hours = self.hours
      dto("NamedOffice", extra: :forbid) do
        Field(Integer, gt: 0, key: "daily-capacity"); attr_reader :daily_capacity
        Field(Optional[String], default: nil, key: "services.id"); attr_reader :service_id
        Field(List[hours], default: -> { [] }, key: "working-hours"); attr_reader :working_hours
        Field(Any, default: nil, key: "extra-data"); attr_reader :extra_data
      end
    end
    let(:input) { { "daily-capacity" => "5", "services.id" => "7", "working-hours" => [{ "opens-at" => "09:00" }], "extra-data" => { "a_b" => 1 } } }

    it "reads String keys by their outside names and keeps the Ruby names in to_h" do
      result = office.validate(input)
      expect(result).to have_attributes(daily_capacity: 5, service_id: "7")
      expect(result.to_h).to eq(daily_capacity: 5, service_id: "7", working_hours: [{ opens_at: "09:00" }], extra_data: { "a_b" => 1 })
      expect(office.validate_to_h(input)).to eq(result.to_h)
    end

    it "writes them in to_wire and to_json, at every level" do
      result = office.validate(input)
      expect(result.to_wire).to eq(input.merge("daily-capacity" => 5))
      expect(JSON.parse(result.to_json)).to eq(input.merge("daily-capacity" => 5))
      expect(office.validate_json(result.to_json)).to eq(result)
    end

    it "takes Ruby names in new" do
      expect(office.new(daily_capacity: 1).to_wire).to eq("daily-capacity" => 1, "services.id" => nil, "working-hours" => [], "extra-data" => nil)
    end

    it "names them in error paths, and reads each error's input by them" do
      failure = office.validate("daily-capacity" => 0, "working-hours" => [{ "opens-at" => 4 }], "daily_capacity" => 1)
      expect(error_list(failure)).to eq([[[:"daily-capacity"], :greater_than], [[:"working-hours", 0, :"opens-at"], :string_type], [["daily_capacity"], :extra_forbidden]])
      expect(failure.error_records.map { |record| record[:input] }).to eq([0, 4, 1]) if failure.respond_to?(:error_records)
    end

    it "documents them in JSON Schema" do
      expect(office.json_schema["properties"].keys).to eq(%w[daily-capacity services.id working-hours extra-data])
      expect(office.json_schema["required"]).to eq(["daily-capacity"])
    end

    it "keeps a model written in an Any under its own names" do
      expect(office.new(daily_capacity: 1, extra_data: [hours.new(opens_at: "1")]).to_wire["extra-data"]).to eq([{ "opens-at" => "1" }])
    end

    it "leaves declared names alone without key:" do
      plain = dto("NamedPlain") { Field(Integer); attr_reader :daily_capacity }
      expect(plain.new(daily_capacity: 1).to_wire).to eq("daily_capacity" => 1)
      expect(plain.schema[:fields].first).not_to have_key(:key)
    end

    it "refuses two fields with one outside name, and a key it could not print" do
      clash = dto("NamedClash") do
        Field(Integer, key: "b"); attr_reader :a
        Field(Integer); attr_reader :b
      end
      expect { clash.schema }.to raise_error(DefinitionError, /fields a, b are all written "b"/)
      ["", "a b", "a\"b", "\#{x}", :a, "-a"].each do |key|
        expect { Field.new(Integer, key: key) }.to raise_error(DefinitionError, /key: must be a String/)
      end
    end
  end

  RSpec.shared_examples "adornment-model conformance: fields told apart when not sent (Unset)" do
    let(:klass) do
      dto("UnsetBreak") do
        Field(Optional[String], default: Unset); attr_reader :break_start
        Field(Integer, default: Unset); attr_reader :capacity
      end
    end

    it "answers Unset for a missing key and keeps a given nil" do
      expect(klass.validate({})).to have_attributes(break_start: Unset, capacity: Unset)
      expect(klass.validate("break_start" => nil)).to have_attributes(break_start: nil, capacity: Unset)
      expect(codes(klass.validate("capacity" => nil))).to eq([:capacity] => :int_type)
    end

    it "leaves unset fields out of every dump" do
      result = klass.validate("break_start" => nil)
      expect(result.to_h).to eq(break_start: nil)
      expect(result.to_wire).to eq("break_start" => nil)
      expect(result.to_json).to eq('{"break_start":null}')
      expect(klass.validate_to_h("break_start" => nil)).to eq(break_start: nil)
      expect(klass.validate_to_h({})).to eq({})
    end

    it "documents them as optional, without a default" do
      %i[input output].each do |mode|
        schema = klass.json_schema(mode: mode)
        expect(schema).not_to have_key("required")
        expect(schema["properties"]["capacity"]).not_to have_key("default")
      end
    end

    it "does the same for a field of any type" do
      inner = dto("UnsetInner") { Field(Integer); attr_reader :n }
      types = { any: Any, one_of: AnyOf[Integer, String], flag: Boolean, name: Symbol, at: Time, on: Date, inner: inner,
                ids: List[Integer], tags: List[String], inners: List[inner], grid: List[List[Integer]],
                sizes: Map[String, Integer], notes: Map[String, String], by_name: Map[String, inner] }
      klass = dto("UnsetTypes") { types.each { |name, type| Field(type, default: Unset); attr_reader name } }
      [klass.validate({}), klass.validate_json("{}"), klass.new].each do |result|
        types.each_key { |name| expect(result.public_send(name)).to equal(Unset), name.to_s }
        expect(result.to_h).to eq({})
      end
      expect(klass.validate_to_h({})).to eq({})
      expect(klass.validate("tags" => ["a"], "notes" => { "k" => "v" }).to_h).to eq(tags: ["a"], notes: { "k" => "v" })
    end

    it "leaves out a field that only a subclass may leave unset, when its instance is written by the parent's fields" do
      parent = dto("UnsetParent") do
        Field(Integer)
        attr_reader :a

        Field(Integer, key: "bB", default: 1)
        attr_reader :b
      end
      child = Class.new(parent) { Field(Integer, default: Unset); attr_reader :a }
      holder = dto("UnsetHolder") { Field(parent); attr_reader :one; Field(List[parent]); attr_reader :many }
      unset = child.validate!({})
      held = holder.validate!("one" => unset, "many" => [unset, { "a" => 2 }])
      expect(held.to_h).to eq(one: { b: 1 }, many: [{ b: 1 }, { a: 2, b: 1 }])
      expect(held.to_wire).to eq("one" => { "bB" => 1 }, "many" => [{ "bB" => 1 }, { "a" => 2, "bB" => 1 }])
      expect(JSON.parse(held.to_json)).to eq(held.to_wire)
      expect(holder.validate_to_h("one" => unset, "many" => [])).to eq(one: { b: 1 }, many: [])
    end
  end

  RSpec.shared_examples "adornment-model conformance: one of several types (AnyOf)" do
    let(:operators) { dto("UnionOperators", extra: :forbid) { Field(String); attr_reader :like } }

    it "keeps a value as the type it has, converting nothing" do
      klass = dto("UnionId") { Field(AnyOf[String, Integer]); attr_reader :id }
      ["5", 5].each { |id| expect(klass.validate("id" => id).id).to eql(id) }
      [5.5, true, nil, [], {}].each { |id| expect(codes(klass.validate("id" => id))).to eq([:id] => :union_type) }
    end

    it "stores text frozen, and refuses text that is not valid" do
      klass = dto("UnionText") { Field(AnyOf[Integer, String]); attr_reader :id }
      text = +"abc"
      expect(klass.validate("id" => text).id).to be_frozen
      expect(text).not_to be_frozen
      expect(klass.validate("id" => (+"\xFF").force_encoding(Encoding::UTF_8))).to be_failure
    end

    it "takes nil through Optional, and in: across the types" do
      klass = dto("UnionFlag") { Field(Optional[AnyOf[Boolean, String]], in: [true, false, "true", "false"]); attr_reader :flag }
      [true, "false", nil].each { |flag| expect(klass.validate("flag" => flag).flag).to eql(flag) }
      expect(codes(klass.validate("flag" => "yes"))).to eq([:flag] => :literal_error)
    end

    it "takes nested classes, lists and maps, and dumps them" do
      operators = self.operators
      klass = dto("UnionFilter") do
        Field(AnyOf[String, operators, List[Integer]]); attr_reader :name
        Field(List[AnyOf[String, Integer]]); attr_reader :ids
        Field(Map[String, AnyOf[Integer, operators]]); attr_reader :by_key
      end
      input = { "name" => { "like" => "a" }, "ids" => ["1", 2], "by_key" => { "x" => 1, "y" => { "like" => "b" } } }
      result = klass.validate(input)
      expect(result.name).to be_an_instance_of(operators)
      dumped = { name: { like: "a" }, ids: ["1", 2], by_key: { "x" => 1, "y" => { like: "b" } } }
      expect(result.to_h).to eq(dumped)
      expect(klass.validate_to_h(input)).to eq(dumped)
      expect(result.to_wire).to eq(input)
      expect(klass.validate(input.merge("name" => [1, 2])).name).to eq([1, 2])
      expect(codes(klass.validate(input.merge("name" => { "like" => 1 })))).to eq([:name] => :union_type)
    end

    it "documents plain types as a type list and the others as anyOf" do
      operators = self.operators
      klass = dto("UnionSchema") do
        Field(AnyOf[String, Integer]); attr_reader :id
        Field(AnyOf[String, operators]); attr_reader :name
      end
      properties = klass.json_schema["properties"]
      expect(properties["id"]["type"]).to eq(%w[string integer])
      expect(properties["name"]["anyOf"]).to eq([{ "type" => "string" }, { "$ref" => "#/$defs/UnionOperators" }])
    end

    describe "a class that reaches itself through an AnyOf" do
      def nested(levels) = levels.times.inject({ "value" => 1 }) { |inner, _| { "value" => inner } }
      def listed(levels) = levels.times.inject({ "items" => "leaf" }) { |inner, _| { "items" => [inner] } }

      let(:expression) do
        dto("UnionExpression") { Field(AnyOf[Integer, UnionExpression]); attr_reader :value }
      end

      it "accepts max_depth nestings, and refuses a deeper value at the outermost AnyOf" do
        expect(expression.validate(nested(64)).value.value).to be_a(expression)
        expect(error_list(expression.validate(nested(65)))).to eq([[[:value], :union_type]])
        shallow = dto("UnionShallow", max_depth: 3) { Field(AnyOf[Integer, UnionShallow]); attr_reader :value }
        expect(shallow.validate(nested(3))).to be_a(shallow)
        expect(error_list(shallow.validate(nested(4)))).to eq([[[:value], :union_type]])
      end

      # Each member starts at depth 0, so before the reader counted, nothing stopped such input but the stack.
      it "returns a Failure for input nested 100,000 deep instead of raising SystemStackError" do
        expect(error_list(expression.validate(nested(100_000)))).to eq([[[:value], :union_type]])
        tree = dto("UnionTree") { Field(AnyOf[String, List[UnionTree]]); attr_reader :items }
        expect(tree.validate(listed(64))).to be_a(tree)
        expect(error_list(tree.validate(listed(100_000)))).to eq([[[:items], :union_type]])
      end

      it "counts through a second class, and takes the smallest max_depth of the cycle" do
        group = dto("UnionGroup", max_depth: 2)
        filter = dto("UnionFilter") { Field(AnyOf[String, UnionGroup]); attr_reader :by }
        group.class_eval { Field(List[UnionFilter]); attr_reader :all }
        two = { "by" => { "all" => [{ "by" => { "all" => [{ "by" => "x" }] } }] } }
        expect(filter.validate(two)).to be_a(filter)
        expect(error_list(filter.validate("by" => { "all" => [two] }))).to eq([[[:by], :union_type]])
      end

      it "starts again for the next value: after a refusal, in another Fiber, and when a validator raised" do
        expect(expression.validate(nested(65))).to be_failure
        expect(expression.validate(nested(64))).to be_a(expression)
        expect(Fiber.new { expression.validate(nested(64)).class }.resume).to eq(expression)
        strict = dto("UnionChecked") do
          Field(AnyOf[Integer, UnionChecked]); attr_reader :value
          Validates(:value)
          def self.small(value) = value == 13 ? raise(NoMemoryError) : value
        end
        expect { strict.validate(nested(40).merge("value" => nested(20).merge("value" => 13))) }.to raise_error(NoMemoryError)
        expect(strict.validate(nested(64))).to be_a(strict)
      end

      it "reads the same through validate_json, a casing and validate_to_h" do
        expect(expression.validate_json(JSON.generate(nested(64)))).to be_a(expression)
        expect(expression.validate_json(JSON.generate(nested(65)))).to be_failure
        expect(expression.cased(:camel).validate(nested(64))).to be_a(expression)
        expect(error_list(expression.cased(:camel).validate(nested(65)))).to eq([[[:value], :union_type]])
        expect(expression.validate_to_h(nested(2))).to eq(value: { value: { value: 1 } })
        expect(expression.validate_to_h(nested(65))).to be_failure
      end

      it "stays within a Fiber's stack at the default max_depth" do
        tree = dto("UnionFiberTree") { Field(AnyOf[String, List[UnionFiberTree]]); attr_reader :items }
        outcome = Fiber.new { [tree.validate(listed(64)).class, tree.validate(listed(5_000)).failure?] }.resume
        expect(outcome).to eq([tree, true])
      end

      it "leaves a class whose AnyOf holds no cycle uncounted" do
        operators = self.operators
        klass = dto("UnionPlain") { Field(AnyOf[String, operators]); attr_reader :name }
        count = ->(model, input) { Fiber.new { [model.validate(input).class, Thread.current[:__adornment_model_any_of_depth]] }.resume }
        expect(count.(klass, "name" => { "like" => "a" })).to eq([klass, nil])
        expect(count.(expression, nested(2))).to eq([expression, 0])
      end

      # Two classes that contain each other: both are tried on every value, and each tries both on what is inside.
      describe "in more than one of the types" do
        # `UnionAnd` and `UnionOr`, told apart by their last field, and how often a field of either was read.
        def operators(*others, **config)
          reads = [0]
          both = { "UnionAnd" => "and", "UnionOr" => "or" }.map { |name, kind| [dto(name, **config), kind] }
          both.each do |klass, kind|
            klass.class_eval do
              Field(Integer, default: 0); attr_reader :rank
              Field(List[AnyOf[Integer, UnionAnd, UnionOr, *others]]); attr_reader :all_items
              Field(String, in: [kind]); attr_reader :kind
              Validates(:rank)
              define_singleton_method(:count) { |value| (reads[0] += 1) && value }
            end
          end
          [UnionAnd, reads]
        end

        def group(kind, *items) = { "rank" => 1, "all_items" => items, "kind" => kind }
        def chain(levels, leaf) = group("and", levels.times.inject(leaf) { |inner, _| group("or", inner) })

        it "reads each value once for each type, however deep the input, taken or refused" do
          [{}, { frozen: false }].each do |config|
            klass, reads = operators(**config)
            camel = ->(value) { value.is_a?(Hash) ? value.to_h { |key, each| [key == "all_items" ? "allItems" : key, each.is_a?(Array) ? each.map(&camel) : each] } : value }
            { 1 => false, "x" => true }.each do |leaf, refused|
              input = chain(12, leaf)
              [-> { klass.validate(input) }, -> { klass.validate_json(JSON.generate(input)) }, -> { klass.validate_to_h(input) },
               -> { klass.cased(:camel).validate(camel.(input)) }].each do |validation|
                reads[0] = 0
                expect([validation.call.is_a?(Model::Failure), config, leaf]).to eq([refused, config, leaf])
                # Two types, for the field of each: 4 at a level. A taken class that is not frozen is built again.
                expect(reads[0]).to be <= (config.empty? ? 4 * 13 : 4 * 13 * 13)
              end
            end
          end
        end

        it "gives every value its own type" do
          klass, = operators
          input = group("and", 1, group("or", 2, group("and", 3)), group("and", group("or"), 4))
          expect(klass.validate(input).to_wire).to eq(input)
          expect(klass.validate(input).all_items.map(&:class)).to eq([Integer, UnionOr, UnionAnd])
          expect(error_list(klass.validate(group("and", 1, group("or", group("nor")), group("or"))))).to eq([[[:all_items, 1], :union_type]])
          untouched = Object.new
          def untouched.hash = raise("called")
          expect(klass.validate(chain(4, 1).merge("other" => untouched))).to be_a(klass)
          expect(error_list(klass.validate(chain(4, untouched)))).to eq([[[:all_items, 0], :union_type]])
        end

        it "counts the depth of an object where it is, also of one given in two places or inside itself" do
          klass, = operators(max_depth: 5)
          two = group("or", group("or", 1))
          fits = chain(3, two)["all_items"][0]
          deep = chain(4, two)["all_items"][0]
          expect(klass.validate(group("and", group("or", group("or", two)), fits))).to be_a(klass)
          expect(error_list(klass.validate(group("and", group("or", group("or", two), deep))))).to eq([[[:all_items, 0], :union_type]])
          expect(error_list(klass.validate(group("and", deep, fits)))).to eq([[[:all_items, 0], :union_type]])
          circle = group("or")
          circle["all_items"] << circle
          expect(error_list(klass.validate(group("and", circle)))).to eq([[[:all_items, 0], :union_type]])
        end

        it "builds an instance for each place that holds the same object, when it is not frozen" do
          leaf = dto("UnionLeaf", frozen: false) { Field(String); attr_reader :name }
          [[operators(frozen: false)[0], group("or", 1)], [operators(leaf)[0], { "name" => "x" }]].each do |klass, given|
            one, two = klass.validate(group("and", group("or", group("or", given, given)))).all_items[0].all_items[0].all_items
            expect(one).to eq(two)
            expect(one).not_to equal(two)
          end
          # In a field of its own, with types that never lead to the others.
          %w[UnionLeft UnionRight].each { |name| dto(name) { Field(AnyOf[Integer, const_get(name)]); attr_reader :"#{name.downcase}" } }
          box = dto("UnionBox") { Field(List[AnyOf[UnionLeft, UnionRight, UnionLeaf]]); attr_reader :boxed }
          given = { "boxed" => [{ "name" => "x" }] * 2 }
          one, two = operators(box)[0].validate(group("and", group("or", group("or", given)))).all_items[0].all_items[0].all_items[0].boxed
          expect(one).not_to equal(two)
        end
      end
    end

    it "refuses declarations that mean nothing" do
      expect { Field.new(AnyOf[String]) }.to raise_error(DefinitionError, /at least two types/)
      expect { Field.new(AnyOf[String, Optional[Integer]]) }.to raise_error(DefinitionError, /cannot be a member/)
      expect { Field.new(AnyOf[String, Any]) }.to raise_error(DefinitionError, /cannot be a member/)
      expect { Field.new(AnyOf[String, Integer], min_length: 1) }.to raise_error(DefinitionError)
      expect { Field.new(AnyOf[String, Integer, in: [1]]) }.to raise_error(DefinitionError, /goes on the Field/)
    end

    # JSON has no dates, times or symbols, and one kind of number: what it writes for them is read as they are,
    # as a field of the type reads it.
    describe "what JSON writes as text or as a whole number" do
      # validate_json's result, which is validate's of the parsed document in a lax class.
      def read(klass, value)
        result = klass.validate_json(JSON.generate({ "v" => value }))
        parsed = klass.validate(JSON.parse(JSON.generate({ "v" => value })))
        expect([result, result.failure? && result.errors]).to eq([parsed, parsed.failure? && parsed.errors])
        result
      end

      it "reads dates, times, symbols and whole numbers, alone and in lists and maps" do
        [[AnyOf[Integer, Date], "2026-10-25", Date.new(2026, 10, 25)],
         [AnyOf[Boolean, Time], "2026-10-25T10:00:00Z", Time.utc(2026, 10, 25, 10)],
         [AnyOf[Integer, Symbol], "open", :open],
         [AnyOf[Float, String], 1, 1.0],
         [AnyOf[Integer, List[Date]], %w[2026-10-25], [Date.new(2026, 10, 25)]],
         [AnyOf[String, List[Float]], [1, 2.5], [1.0, 2.5]],
         [AnyOf[Integer, Map[Integer, Symbol]], { "1" => "a" }, { 1 => :a }],
         [AnyOf[Integer, List[AnyOf[Boolean, Date]]], [true, "2026-10-25"], [true, Date.new(2026, 10, 25)]]].each do |type, given, stored|
          klass = dto("UnionRead") { Field(type); attr_reader :v }
          result = read(klass, given)
          expect([type, result.failure? ? result.errors : result.v]).to eql([type, stored])
          expect(result.v).to be_frozen
          expect(klass.validate_to_h("v" => given)).to eq(result.to_h)
        end
      end

      it "reads a date by its format:, and refuses text that is none, and the type's constraints" do
        klass = dto("UnionDated") { Field(AnyOf[Integer, List[Date, format: "%d/%m/%Y", ge: Date.new(2020)]]); attr_reader :v }
        expect(read(klass, ["25/10/2026"]).v).to eq([Date.new(2026, 10, 25)])
        [["2026-10-25"], ["30/02/2026"], ["25/10/2019"], ["soon"], "25/10/2026"].each { |v| expect(codes(read(klass, v))).to eq([:v] => :union_type) }
      end

      it "keeps a value that already is one of the types, wherever that type stands" do
        [[AnyOf[Float, Integer], 1], [AnyOf[Integer, Float], 1.5], [AnyOf[Date, String], "2026-10-25"], [AnyOf[Symbol, String], "a"],
         [AnyOf[List[Float], List[Integer]], [1, 2]], [AnyOf[Map[String, Float], Map[String, Integer]], { "a" => 1 }]].each do |type, given|
          expect([type, read(dto("UnionKept") { Field(type); attr_reader :v }, given).v]).to eql([type, given])
        end
      end

      it "converts nothing else" do
        klass = dto("UnionExact") { Field(AnyOf[Integer, Float, Boolean, Date]); attr_reader :v }
        ["5", "1.5", "true", "", nil, [], {}].each { |v| expect([v, codes(read(klass, v))]).to eq([v, { [:v] => :union_type }]) }
        whole = dto("UnionWhole") { Field(AnyOf[Integer, Date]); attr_reader :v }
        expect(codes(read(whole, 1.0))).to eq([:v] => :union_type)
        huge = dto("UnionHuge") { Field(AnyOf[Float, Date]); attr_reader :v }
        expect(codes(read(huge, 10**400))).to eq([:v] => :union_type)
      end

      it "reads them in a strict class from JSON only" do
        klass = dto("UnionStrict", mode: :strict) { Field(AnyOf[Float, Date]); attr_reader :v }
        expect(klass.validate_json('{"v":1}').v).to eql(1.0)
        expect(klass.validate_json('{"v":"2026-10-25"}').v).to eq(Date.new(2026, 10, 25))
        [1, "2026-10-25"].each { |v| expect(codes(klass.validate("v" => v))).to eq([:v] => :union_type) }
        expect(codes(klass.validate_json('{"v":"1"}'))).to eq([:v] => :union_type)
      end

      it "reads a nested class as its own mode: does, from JSON or not, in the order of the types" do
        dto("UnionStrictEvent", mode: :strict) { Field(Date); attr_reader :on }
        dto("UnionLaxEvent") { Field(Date); attr_reader :on }
        dto("UnionNamed") { Field(Any, default: nil); attr_reader :on }
        strict = dto("UnionEvents") { Field(List[AnyOf[UnionStrictEvent, UnionNamed]]); attr_reader :v }
        lax = dto("UnionLaxEvents") { Field(Map[Integer, AnyOf[UnionLaxEvent, UnionNamed]]); attr_reader :v }
        json = '{"on":"2026-10-25"}'
        expect(strict.validate_json(%({"v":[#{json}]})).v).to eq([UnionStrictEvent.new(on: Date.new(2026, 10, 25))])
        expect(strict.validate("v" => [{ "on" => "2026-10-25" }]).v).to eq([UnionNamed.new(on: "2026-10-25")])
        expect(read(lax, { "1" => { "on" => "2026-10-25" } }).v).to eq(1 => UnionLaxEvent.new(on: Date.new(2026, 10, 25)))
      end

      it "reads them in a casing" do
        dto("UnionCasedEvent", mode: :strict) { Field(Date); attr_reader :starts_on }
        klass = dto("UnionCased") { Field(AnyOf[Float, Date, UnionCasedEvent, Map[Integer, UnionCasedEvent]]); attr_reader :any_value }
        camel = klass.cased(:camel)
        day = Date.new(2026, 10, 25)
        event = UnionCasedEvent.new(starts_on: day)
        [["2026-10-25", day], [1, 1.0]].each do |given, stored|
          expect(camel.validate("anyValue" => given).any_value).to eql(stored)
          expect(camel.validate_json(JSON.generate({ "anyValue" => given })).any_value).to eql(stored)
        end
        expect(camel.validate_json('{"anyValue":{"startsOn":"2026-10-25"}}').any_value).to eq(event)
        expect(camel.validate_json('{"anyValue":{"7":{"startsOn":"2026-10-25"}}}').any_value).to eq(7 => event)
      end

      # Each class is read once at every level, so the time follows the size of the input.
      it "reads a class nested in a map or a list once, however deep the input, taken or refused" do
        reads = 0
        dto("UnionCounted") do
          Field(Integer); attr_reader :n
          Field(AnyOf[Integer, Date, Map[Symbol, UnionCounted], List[AnyOf[Float, UnionCounted]]]); attr_reader :v
          Validates(:n)
          define_singleton_method(:count) { |value| (reads += 1) && value }
        end
        [->(inner) { { "a" => inner } }, ->(inner) { [inner] }].each do |wrap|
          { "2026-10-25" => UnionCounted, "x" => Model::Failure }.each do |leaf, outcome|
            input = 20.times.inject({ "n" => 1, "v" => leaf }) { |inner, _| { "n" => 1, "v" => wrap.(inner) } }
            [-> { UnionCounted.validate_json(JSON.generate(input)) }, -> { UnionCounted.validate(input) }].each do |validation|
              reads = 0
              expect([leaf, validation.call.class, reads]).to eq([leaf, outcome, 21])
            end
          end
        end
      end
    end
  end
end

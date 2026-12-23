# frozen_string_literal: true

# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: recursive classes and max_depth" do
    def chain(levels, leaf = { "v" => 1 })
      node = leaf
      levels.times { node = { "v" => 1, "next" => node } }
      node
    end

    let!(:node) do
      dto("Node") do
        Field(Integer)
        attr_reader :v

        Field(Optional[Node], default: nil)
        attr_reader :next
      end
    end

    it "returns depth_exceeded for deeply nested input instead of raising SystemStackError" do
      result = node.validate(chain(100_000))
      expect(result).to be_a(Adornment::Model::Failure)
      expect(error_list(result)).to eq([[[:next] * 65, :depth_exceeded]])
      expect(result.errors.first.message).to eq("Input is nested deeper than 64 levels")
    end

    it "accepts exactly max_depth nestings (default 64)" do
      expect(node.validate(chain(64))).to be_a(node)
      expect(node.validate(chain(65)).errors.first.code).to eq(:depth_exceeded)
    end

    it "takes max_depth from the configuration of the recursive class" do
      shallow = dto("Shallow", max_depth: 2) { Field(Optional[Shallow], default: nil); attr_reader :next }
      expect(shallow.validate({ "next" => { "next" => {} } })).to be_a(shallow)
      expect(error_list(shallow.validate({ "next" => { "next" => { "next" => {} } } }))).to eq([[%i[next next next], :depth_exceeded]])
    end

    it "counts depth through mutual recursion" do
      a = dto("A", max_depth: 3)
      b = dto("B", max_depth: 3) { Field(Optional[A], default: nil); attr_reader :a }
      a.class_eval { Field(Optional[B], default: nil); attr_reader :b }
      input = { "b" => { "a" => { "b" => { "a" => { "b" => {} } } } } }
      expect(error_list(a.validate(input))).to eq([[%i[b a b a], :depth_exceeded]])
      expect(Adornment::Model::IR.recursive?(a) && Adornment::Model::IR.recursive?(b)).to be(true)
    end

    it "starts counting at zero when a non-recursive class nests a recursive one" do
      wrap = dto("Wrap") { Field(Node); attr_reader :n }
      expect(wrap.validate("n" => chain(64))).to be_a(wrap)
      expect(error_list(wrap.validate("n" => chain(65)))).to eq([[[:n] + [:next] * 65, :depth_exceeded]])
    end

    it "checks max_depth: at the include line, capped at 256" do
      expect { Adornment::Model[max_depth: 0] }.to raise_error(ArgumentError, /max_depth: must be an Integer in 1..256/)
      expect { Adornment::Model[max_depth: 257] }.to raise_error(ArgumentError, /max_depth:/)
      expect { Adornment::Model[max_depth: 1.5] }.to raise_error(ArgumentError, /max_depth:/)
    end

    it "stays within the smallest default stack at the cap: a Fiber's (validation and reading the errors)" do
      deepest = dto("Deepest", max_depth: 256) { Field(Optional[Deepest], default: nil); attr_reader :next }
      outcome = Fiber.new do
        result = deepest.validate(chain(300, {})) # 300 levels of "next"
        [result.errors.first.code, result.errors.first.path.size]
      end.resume
      expect(outcome).to eq([:depth_exceeded, 257])
      expect(Thread.new { deepest.validate(chain(256, {})).class }.value).to eq(deepest)
    end

    # What holds the class takes its own share of the stack at every level: a map, a list of maps, and a
    # custom validator on each of them. All of it fits a Fiber at the default max_depth; how much deeper an
    # engine reads there is its own (README, "max_depth:").
    it "stays within a Fiber's stack at the default max_depth, whatever holds the class" do
      in_map = dto("FiberInMap") { Field(Optional[Map[String, FiberInMap]], default: nil); attr_reader :inner }
      in_lists = dto("FiberInLists") { Field(Optional[List[Map[String, List[FiberInLists]]]], default: nil); attr_reader :inner }
      validated = dto("FiberValidated") do
        def self.same(value) = value
        Field(Optional[List[Map[String, FiberValidated, validate: :same], validate: :same]], default: nil)
        attr_reader :inner
      end
      shapes = { in_map => ->(inner) { { "k" => inner } }, in_lists => ->(inner) { [{ "k" => [inner] }] }, validated => ->(inner) { [{ "k" => inner }] } }

      shapes.each do |model, wrap|
        nested = ->(levels) { levels.times.reduce({ "inner" => nil }) { |inner, _| { "inner" => wrap.(inner) } } }
        outcome = Fiber.new { [model.validate(nested.(64)).class, model.validate(nested.(65)).errors.map(&:code)] }.resume
        expect(outcome).to eq([model, [:depth_exceeded]]), model.name
      end
    end
  end
end

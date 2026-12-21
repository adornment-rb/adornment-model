# frozen_string_literal: true

# `Adornment::Model[frozen: false]`: instances stay unfrozen, their values do not.
RSpec.describe "frozen: configuration" do
  %i[codegen plain].each do |engine|
    context "with the #{engine} engine" do
      let(:klass) do
        dto("Loose", frozen: false, engine: engine) do
          Field(String)
          attr_reader :name

          Field(List[Integer])
          attr_reader :ids
        end
      end

      it "leaves the instance unfrozen and the field values frozen" do
        instance = klass.validate("name" => +"a", "ids" => [1])
        expect(instance).not_to be_frozen
        expect(instance.name).to be_frozen
        expect(instance.ids).to be_frozen
        expect(klass.new(name: "b", ids: []).frozen?).to be(false)
      end

      it "is inherited, and a subclass can set it back" do
        sub = Class.new(klass) { Field(Integer); attr_reader :n }
        expect(sub.new(name: "a", ids: [], n: 1)).not_to be_frozen
        strict = Class.new(klass) { include Adornment::Model[frozen: true] }
        expect(strict.new(name: "a", ids: [])).to be_frozen
      end
    end
  end

  it "defaults to frozen instances" do
    expect(dto("Tight") { Field(Integer); attr_reader :n }.new(n: 1)).to be_frozen
  end

  it "lets an exception class take its backtrace and cause when raised" do
    error = Class.new(StandardError) do
      include Adornment::Model[frozen: false]

      Field(Integer)
      attr_reader :n
    end
    raised = begin
      begin
        raise ArgumentError, "inner"
      rescue ArgumentError
        raise error.new(n: 1)
      end
    rescue error => e
      e
    end
    expect(raised.backtrace).not_to be_nil
    expect(raised.cause).to be_a(ArgumentError)
  end

  it "takes only true or false" do
    expect { Adornment::Model[frozen: :yes] }.to raise_error(ArgumentError, /frozen: must be one of true, false/)
  end
end

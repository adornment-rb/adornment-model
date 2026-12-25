# frozen_string_literal: true

RSpec.describe "Model.json_writer" do
  around do |example|
    before = Model.json_writer
    example.run
  ensure
    Model.json_writer = before
  end

  it "is what a gem sets, and nothing here calls it" do
    klass = dto { Field Integer; attr_reader :id }
    Model.json_writer = Object.new # has no `build`: a call would raise
    instance = klass.validate_attributes({ id: 1 })
    expect([instance.to_json, klass.validate_attributes_to_h({ id: 1 })]).to eq(['{"id":1}', { id: 1 }])
    expect(klass.cased(:camel).validate_attributes_to_wire({ id: 1 })).to eq("id" => 1)
  end
end

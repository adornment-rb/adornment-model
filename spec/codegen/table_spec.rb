# frozen_string_literal: true

# The table of values a generated source refers to: its indexes follow the values' keys, so that the
# source does not depend on the order it is written in.
RSpec.describe "Codegen table" do
  def table = Model::Engines::Codegen::Table.new(:MODEL_T)

  it "numbers the values by their keys, a field's together, whatever order they are referred to in" do
    keys = [[:root], [:path, 0], [:error, 0, :int_type], [:constraint, :item, 0, 2, :in], [:path, 1], [:error, 1, :missing], [:item_error, 10, :int_type], [:path, 2]]
    values = keys.to_h { |key| [key, "value of #{key}"] }
    results = Array.new(20) do |seed|
      table = self.table
      refs = keys.shuffle(random: Random.new(seed)).to_h { |key| [key, table.ref(*key) { values.fetch(key) }] }
      [table.number(keys.map { |key| refs.fetch(key) }.join(" ")), table.to_a]
    end
    order = [[:root], [:constraint, :item, 0, 2, :in], [:error, 0, :int_type], [:path, 0], [:error, 1, :missing], [:path, 1], [:path, 2], [:item_error, 10, :int_type]]
    expect(results.uniq).to eq([["MODEL_T[0] MODEL_T[3] MODEL_T[2] MODEL_T[1] MODEL_T[5] MODEL_T[4] MODEL_T[7] MODEL_T[6]", order.map { |key| values.fetch(key) }]])
    expect(results.last.last).to be_frozen
  end

  it "builds a key's value once, and gives one object one index: its smallest key's" do
    table = self.table
    shared = Object.new
    other = Object.new
    late = table.ref(:class, 3) { shared }
    refs = [table.ref(:class, 2) { other }, table.ref(:class, 1) { shared }, table.ref(:class, 1) { raise "built twice" }]
    expect(table.once(:class, 2) { raise "built twice" }).to equal(other)
    expect(table.number([late, *refs].join(" "))).to eq("MODEL_T[0] MODEL_T[1] MODEL_T[0] MODEL_T[0]")
    expect(table.to_a).to eq([shared, other])
  end

  it "keeps equal but distinct objects apart" do
    table = self.table
    table.ref(:default, 0) { +"a" }
    table.ref(:default, 1) { +"a" }
    expect(table.to_a.size).to eq(2)
  end
end

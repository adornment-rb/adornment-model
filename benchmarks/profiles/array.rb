# frozen_string_literal: true

# Profile "array" (phase 4): an order with 1000 nested items, lax, string keys, undeclared keys
# forbidden, max_items 5000.
#
#   Order { items: [Item] (max_items: 5000) }
#   Item  { sku: String matching /\A[A-Z0-9-]+\z/, qty: Integer > 0, price: Float >= 0 }
#
# "every item invalid" fails two fields in each of the 1000 items (2000 errors).
module Profiles
  module Array1000
    ITEMS = 1000
    VALID = JSON.generate({ "items" => Array.new(ITEMS) { |i| { "sku" => "SKU-#{i}", "qty" => (i % 9) + 1, "price" => 9.99 } } })
    INVALID = JSON.generate({ "items" => Array.new(ITEMS) { { "sku" => "bad sku", "qty" => 0, "price" => 1.0 } } })

    CASES = {
      "array 1000 lax valid" => [VALID, {}, :ok],
      "array 1000 lax valid (frozen strings)" => [VALID, { freeze: true }, :ok],
      "array 1000 lax every item invalid" => [INVALID, {}, :error]
    }.freeze

    SKU = /\A[A-Z0-9-]+\z/

    module_function

    def cases(impl)
      call = public_send(impl)
      CASES.to_h { |name, (json, options, expected)| [name, [call, JSON.parse(json, **options), expected]] }
    end

    def model
      klass = model_class
      ->(input) { klass.validate(input) }
    end

    # @return [Class] the compiled class (also for json.rb)
    def model_class
      item = Class.new do
        include Adornment::Model[mode: :lax, extra: :forbid]
        Field(String, pattern: SKU)
        attr_reader :sku
        Field(Integer, gt: 0)
        attr_reader :qty
        Field(Float, ge: 0.0)
        attr_reader :price
      end
      order = Class.new { include Adornment::Model[mode: :lax, extra: :forbid] }
      order.Field(Adornment::Model::List[item], max_items: 5000)
      order.attr_reader(:items)
      order.__model_compile!
    end

    def dry
      types = Module.new { include Dry.Types() }
      item = Class.new(Dry::Struct) do
        attribute :sku, types::String
        attribute :qty, types::Integer
        attribute :price, types::Float
      end
      order = Class.new(Dry::Struct) { attribute :items, types::Array.of(item) }
      schema = Dry::Schema.Params do
        config.validate_keys = true
        required(:items).value(:array, max_size?: 5000).each do
          hash do
            required(:sku).filled(:string, format?: SKU)
            required(:qty).filled(:integer, gt?: 0)
            required(:price).filled(:float, gteq?: 0.0)
          end
        end
      end
      lambda do |input|
        result = schema.call(input)
        result.success? ? order.new(result.to_h) : result
      end
    end

    def plain = ->(input) { PlainArray.validate(input) }
    def robust = ->(input) { PlainRobust::List.validate(input) }
  end
end

# The hand-written baseline for the "array" profile.
module PlainArray
  ITEM_KEYS = %w[sku qty price].freeze

  class Item
    attr_reader :sku, :qty, :price

    def initialize(sku, qty, price)
      @sku = sku
      @qty = qty
      @price = price
      freeze
    end

    def self.validate(input)
      return { [] => :type } unless input.is_a?(Hash)

      errors = nil
      sku = PlainFlat.string(input["sku"], true)
      if sku.nil? then (errors ||= {})[[:sku]] = :type
      elsif !Profiles::Array1000::SKU.match?(sku) then (errors ||= {})[[:sku]] = :pattern
      end
      qty = PlainFlat.integer(input["qty"], true)
      if qty.nil? then (errors ||= {})[[:qty]] = :type
      elsif qty <= 0 then (errors ||= {})[[:qty]] = :gt
      end
      price = PlainNested.float(input["price"])
      if price.nil? then (errors ||= {})[[:price]] = :type
      elsif price.negative? then (errors ||= {})[[:price]] = :ge
      end
      input.each_key { |k| (errors ||= {})[[k]] = :extra unless ITEM_KEYS.include?(k) } if input.size != 3
      return errors if errors

      sku = sku.dup.freeze unless sku.frozen?
      new(sku, qty, price)
    end
  end

  class Order
    attr_reader :items

    def initialize(items)
      @items = items
      freeze
    end
  end

  def self.validate(input)
    return { [] => :type } unless input.is_a?(Hash)

    errors = nil
    list = input["items"]
    if !list.is_a?(Array) then (errors ||= {})[[:items]] = :type
    elsif list.size > 5000 then (errors ||= {})[[:items]] = :max_items
    else
      out = Array.new(list.size)
      list.each_with_index do |raw, i|
        item = Item.validate(raw)
        if item.is_a?(Hash)
          errors ||= {}
          item.each { |path, code| errors[[:items, i, *path]] = code }
        else
          out[i] = item
        end
      end
    end
    input.each_key { |k| (errors ||= {})[[k]] = :extra unless k == "items" } if input.size != 1
    errors || Order.new(out.freeze)
  end
end

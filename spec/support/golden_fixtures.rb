# frozen_string_literal: true

# Fixture schemas for the per-schema golden files in test/golden/: every shape the code
# generator emits, under every `mode:` x `extra:` x `keys:` combination. Each fixture builds its
# classes for one configuration and returns them in a fixed order; the golden file is their
# `__model_source`, one after another.
module GoldenFixtures
  CONFIGS = %i[lax strict].product(%i[ignore forbid], %i[string symbol]).map do |mode, extra, keys|
    { mode: mode, extra: extra, keys: keys }
  end.freeze

  module_function

  def dto(config, &body)
    klass = Class.new
    klass.include(Adornment::Model[**config])
    klass.class_eval(&body) if body
    klass
  end

  FIXTURES = {
    "flat" => lambda do |config|
      [dto(config) do
        Field(Integer, gt: 0)
        attr_reader :id
        Field(String, min_length: 1, max_length: 50, pattern: /\A[a-z ]+\z/)
        attr_reader :name
        Field(Float, ge: 0.0, le: 1.0)
        attr_reader :score
        Field(Adornment::Model::Boolean)
        attr_reader :active
        Field(Symbol, in: %i[admin user])
        attr_reader :role
        Field(Integer, in: [1, 2, 3])
        attr_reader :level
      end]
    end,
    "nested" => lambda do |config|
      geo = dto(config) do
        Field(Float, ge: -90.0, le: 90.0)
        attr_reader :lat
      end
      address = dto(config) do
        Field(String, min_length: 1)
        attr_reader :street
        Field(geo)
        attr_reader :geo
      end
      customer = dto(config) do
        Field(String)
        attr_reader :name
        Field(address)
        attr_reader :address
      end
      [customer, address, geo]
    end,
    "recursive" => lambda do |config|
      node = dto(config) do
        Field(Integer)
        attr_reader :v
        Field(Optional[self], default: nil)
        attr_reader :next
        Field(List[self], default: [])
        attr_reader :kids
      end
      a = dto(config.merge(max_depth: 10))
      b = dto(config) do
        Field(Optional[a], default: nil)
        attr_reader :a
      end
      a.class_eval do
        Field(Optional[b], default: nil)
        attr_reader :b
      end
      [node, a, b]
    end,
    "list_scalars" => lambda do |config|
      [dto(config) do
        Field(List[Integer, gt: 0], min_items: 1, max_items: 5)
        attr_reader :ids
        Field(List[String, max_length: 3])
        attr_reader :tags
        Field(List[Float])
        attr_reader :weights
        Field(Optional[List[Symbol, in: %i[a b]]], default: nil)
        attr_reader :flags
      end]
    end,
    "list_dtos" => lambda do |config|
      item = dto(config) do
        Field(String, pattern: /\A[A-Z0-9-]+\z/)
        attr_reader :sku
        Field(Integer, gt: 0)
        attr_reader :qty
      end
      order = dto(config) do
        Field(List[item], max_items: 100)
        attr_reader :items
        Field(Optional[List[item]], default: nil)
        attr_reader :extras
      end
      [order, item]
    end,
    "optional_default_factory" => lambda do |config|
      inner = dto(config) do
        Field(Integer, default: 1)
        attr_reader :n
      end
      [dto(config) do
        Field(Optional[String], default: nil)
        attr_reader :nick
        Field(Integer, default: 10, le: 100)
        attr_reader :limit
        Field(Optional[String], default: "user")
        attr_reader :role
        Field(List[String], default: -> { [] })
        attr_reader :tags
        Field(Adornment::Model::Boolean, default: true)
        attr_reader :active
        Field(Optional[inner], default: nil)
        attr_reader :inner
        Field(inner, default: -> { inner.validate({}) })
        attr_reader :inner2
      end, inner]
    end,
    "custom_validators" => lambda do |config|
      [dto(config) do
        Field(String, min_length: 1)
        attr_reader :name
        Field(Integer)
        attr_reader :age
        Field(Optional[List[String]], default: nil)
        attr_reader :tags

        Validates(:name)
        def self.strip(value) = value.strip

        Validates(:age, :tags)
        def self.sane(value) = value
      end]
    end
  }.freeze

  # @return [Hash{String => String}] file name => golden text, for every fixture and config
  def render_all
    FIXTURES.flat_map do |name, build|
      CONFIGS.map do |config|
        classes = build.call(config)
        classes.each(&:__model_compile!)
        text = classes.each_with_index.map { |klass, i| "# ---- class #{i}\n#{klass.__model_source}" }.join("\n")
        ["#{name}_#{config.values.join('_')}.rb", text]
      end
    end.to_h
  end
end

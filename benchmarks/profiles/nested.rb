# frozen_string_literal: true

# Profile "nested" (phase 3): three levels, lax, string keys, undeclared keys forbidden at every
# level.
#
#   Customer { name: String 1..50, address: Address }
#   Address  { street: String >= 1 char, city: String, geo: Geo }
#   Geo      { lat: Float -90..90, lng: Float -180..180 }
module Profiles
  module Nested
    VALID = %({"name":"Ada","address":{"street":"1 Main St","city":"London","geo":{"lat":51.5,"lng":-0.12}}})
    INVALID = %({"name":"Ada","address":{"street":"","city":7,"geo":{"lat":95.0,"lng":"x"}}})

    CASES = {
      "nested lax valid" => [VALID, {}, :ok],
      "nested lax valid (frozen strings)" => [VALID, { freeze: true }, :ok],
      "nested lax invalid (4 errors, 2 levels down)" => [INVALID, {}, :error]
    }.freeze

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
      geo = Class.new do
        include Adornment::Model[mode: :lax, extra: :forbid]
        Field(Float, ge: -90.0, le: 90.0)
        attr_reader :lat
        Field(Float, ge: -180.0, le: 180.0)
        attr_reader :lng
      end
      address = Class.new { include Adornment::Model[mode: :lax, extra: :forbid] }
      address.Field(String, min_length: 1)
      address.attr_reader(:street)
      address.Field(String)
      address.attr_reader(:city)
      address.Field(geo)
      address.attr_reader(:geo)
      customer = Class.new { include Adornment::Model[mode: :lax, extra: :forbid] }
      customer.Field(String, min_length: 1, max_length: 50)
      customer.attr_reader(:name)
      customer.Field(address)
      customer.attr_reader(:address)
      customer.__model_compile!
    end

    def dry
      types = Module.new { include Dry.Types() }
      geo = Class.new(Dry::Struct) do
        attribute :lat, types::Float
        attribute :lng, types::Float
      end
      address = Class.new(Dry::Struct) do
        attribute :street, types::String
        attribute :city, types::String
        attribute :geo, geo
      end
      customer = Class.new(Dry::Struct) do
        attribute :name, types::String
        attribute :address, address
      end
      schema = Dry::Schema.Params do
        config.validate_keys = true
        required(:name).filled(:string, min_size?: 1, max_size?: 50)
        required(:address).hash do
          required(:street).filled(:string, min_size?: 1)
          required(:city).filled(:string)
          required(:geo).hash do
            required(:lat).filled(:float, gteq?: -90.0, lteq?: 90.0)
            required(:lng).filled(:float, gteq?: -180.0, lteq?: 180.0)
          end
        end
      end
      lambda do |input|
        result = schema.call(input)
        result.success? ? customer.new(result.to_h) : result
      end
    end

    def plain = ->(input) { PlainNested::Customer.validate(input) }
    def robust = ->(input) { PlainRobust::Nested::Customer.validate(input) }
  end
end

# The hand-written baseline for the "nested" profile: one validator per level, nested errors
# prefixed with the field (a Hash of path Arrays, built only on failure).
module PlainNested
  FLOAT = /\A[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?\z/

  def self.float(value)
    return value if value.instance_of?(Float) && value.finite?
    return value.to_f if value.is_a?(Integer)
    return nil unless value.is_a?(String) && FLOAT.match?(value)

    number = Float(value, exception: false)
    number&.finite? ? number : nil
  end

  def self.merge(errors, key, nested)
    errors ||= {}
    nested.each { |path, code| errors[[key, *path]] = code }
    errors
  end

  class Geo
    attr_reader :lat, :lng

    def initialize(lat, lng)
      @lat = lat
      @lng = lng
      freeze
    end

    def self.validate(input)
      return { [] => :type } unless input.is_a?(Hash)

      errors = nil
      lat = PlainNested.float(input["lat"])
      if lat.nil? then (errors ||= {})[[:lat]] = :type
      elsif lat < -90.0 || lat > 90.0 then (errors ||= {})[[:lat]] = :range
      end
      lng = PlainNested.float(input["lng"])
      if lng.nil? then (errors ||= {})[[:lng]] = :type
      elsif lng < -180.0 || lng > 180.0 then (errors ||= {})[[:lng]] = :range
      end
      input.each_key { |k| (errors ||= {})[[k]] = :extra unless k == "lat" || k == "lng" } if input.size != 2
      errors || new(lat, lng)
    end
  end

  class Address
    attr_reader :street, :city, :geo

    def initialize(street, city, geo)
      @street = street
      @city = city
      @geo = geo
      freeze
    end

    KEYS = %w[street city geo].freeze

    def self.validate(input)
      return { [] => :type } unless input.is_a?(Hash)

      errors = nil
      street = PlainFlat.string(input["street"], true)
      if street.nil? then (errors ||= {})[[:street]] = :type
      elsif street.empty? then (errors ||= {})[[:street]] = :min_length
      end
      city = PlainFlat.string(input["city"], true)
      (errors ||= {})[[:city]] = :type if city.nil?
      geo = Geo.validate(input["geo"])
      errors = PlainNested.merge(errors, :geo, geo) if geo.is_a?(Hash)
      input.each_key { |k| (errors ||= {})[[k]] = :extra unless KEYS.include?(k) } if input.size != 3
      return errors if errors

      street = street.dup.freeze unless street.frozen?
      city = city.dup.freeze unless city.frozen?
      new(street, city, geo)
    end
  end

  class Customer
    attr_reader :name, :address

    def initialize(name, address)
      @name = name
      @address = address
      freeze
    end

    def self.validate(input)
      return { [] => :type } unless input.is_a?(Hash)

      errors = nil
      name = PlainFlat.string(input["name"], true)
      if name.nil? then (errors ||= {})[[:name]] = :type
      elsif name.empty? || name.length > 50 then (errors ||= {})[[:name]] = :length
      end
      address = Address.validate(input["address"])
      errors = PlainNested.merge(errors, :address, address) if address.is_a?(Hash)
      input.each_key { |k| (errors ||= {})[[k]] = :extra unless k == "name" || k == "address" } if input.size != 2
      return errors if errors

      name = name.dup.freeze unless name.frozen?
      new(name, address)
    end
  end
end

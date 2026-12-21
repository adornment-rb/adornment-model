# frozen_string_literal: true

# Profile "flat": five scalar fields with constraints, string keys, undeclared keys forbidden.
#
#   id: Integer > 0, name: String 1..50 chars, email: String matching /@/,
#   age: Integer 0..150, active: Boolean
#
# Inputs come from JSON.parse, so their strings are mutable (each implementation that freezes
# strings pays one copy per string; "frozen" uses `freeze: true`).
module Profiles
  module Flat
    TYPED = %({"id":42,"name":"Ada Lovelace","email":"ada@example.com","age":36,"active":true})
    TEXT = %({"id":"42","name":"Ada Lovelace","email":"ada@example.com","age":"36","active":"true"})
    INVALID = %({"id":0,"name":"","email":"nope","age":200,"active":"maybe"})
    STRICT_INVALID = %({"id":"42","name":7,"email":"ada@example.com","age":36.5,"active":"true"})

    # case => [mode, input JSON, parse options, expected outcome]
    CASES = {
      "flat lax valid (typed)" => [:lax, TYPED, {}, :ok],
      "flat lax valid (typed, frozen strings)" => [:lax, TYPED, { freeze: true }, :ok],
      "flat lax valid (text)" => [:lax, TEXT, {}, :ok],
      "flat lax invalid" => [:lax, INVALID, {}, :error],
      "flat strict valid" => [:strict, TYPED, {}, :ok],
      "flat strict invalid" => [:strict, STRICT_INVALID, {}, :error]
    }.freeze

    module_function

    # @return [Hash{String => [Proc, Object, Symbol]}] case => [call, input, expected outcome]
    def cases(impl)
      validators = public_send(impl)
      CASES.to_h do |name, (mode, json, options, expected)|
        [name, [validators.fetch(mode), JSON.parse(json, **options), expected]]
      end
    end

    # --- adornment-model ---------------------------------------------------------------------
    # One lambda per mode, each with its own call site (one block for both would give YJIT one
    # call site with two receiver classes: measured 2.0M instead of 5.4M on flat strict).
    def model
      lax, strict = model_classes.values_at(:lax, :strict)
      { lax: ->(input) { lax.validate(input) }, strict: ->(input) { strict.validate(input) } }
    end

    # @return [Hash{Symbol => Class}] mode => the compiled class (also for json.rb)
    def model_classes
      fields = [[:id, Integer, { gt: 0 }], [:name, String, { min_length: 1, max_length: 50 }], [:email, String, { pattern: /@/ }],
                [:age, Integer, { ge: 0, le: 150 }], [:active, Adornment::Model::Boolean, {}]]
      build = lambda do |mode|
        klass = Class.new { include Adornment::Model[mode: mode, extra: :forbid] }
        fields.each do |name, type, constraints|
          klass.Field(type, **constraints)
          klass.attr_reader(name)
        end
        klass.__model_compile!
      end
      { lax: build.call(:lax), strict: build.call(:strict) }
    end

    # --- dry-schema (Params for lax, JSON for strict) + dry-struct ------------------------------
    def dry
      types = Module.new { include Dry.Types() }
      struct = Class.new(Dry::Struct) do
        attribute :id, types::Integer
        attribute :name, types::String
        attribute :email, types::String
        attribute :age, types::Integer
        attribute :active, types::Bool
      end
      rules = proc do
        config.validate_keys = true
        required(:id).filled(:integer, gt?: 0)
        required(:name).filled(:string, min_size?: 1, max_size?: 50)
        required(:email).filled(:string, format?: /@/)
        required(:age).filled(:integer, gteq?: 0, lteq?: 150)
        required(:active).filled(:bool)
      end
      build = lambda do |schema|
        lambda do |input|
          result = schema.call(input)
          result.success? ? struct.new(result.to_h) : result
        end
      end
      { lax: build.call(Dry::Schema.Params(&rules)), strict: build.call(Dry::Schema.JSON(&rules)) }
    end

    # --- hand-written plain Ruby: the same checks, written out by hand ---------------------------
    def plain
      { lax: ->(input) { PlainFlat.validate(input, true) }, strict: ->(input) { PlainFlat.validate(input, false) } }
    end

    # --- the same, keeping adornment-model's invariant (profiles/robust.rb) --------------------------------------
    def robust
      { lax: ->(input) { PlainRobust::Flat.validate(input, true) }, strict: ->(input) { PlainRobust::Flat.validate(input, false) } }
    end
  end
end

# The "ideal" baseline: what a careful programmer writes by hand for this one schema.
class PlainFlat
  attr_reader :id, :name, :email, :age, :active

  KEYS = %w[id name email age active].freeze
  INT = /\A[+-]?[0-9]+\z/
  EMAIL = /@/

  def initialize(id, name, email, age, active)
    @id = id
    @name = name
    @email = email
    @age = age
    @active = active
    freeze
  end

  def self.integer(value, lax)
    return value if value.instance_of?(Integer)
    return nil unless lax

    if value.is_a?(String) then INT.match?(value) ? value.to_i : nil
    elsif value.instance_of?(Float) && value.finite? && value == value.floor then value.to_i
    end
  end

  def self.string(value, lax)
    return value if value.instance_of?(String)
    return nil unless lax

    if value.is_a?(String) then String.new(value).freeze
    elsif value.is_a?(Symbol) then value.name
    end
  end

  def self.boolean(value, lax)
    return value if value == true || value == false
    return nil unless lax && value.is_a?(String)

    if %w[true 1 on yes].any? { |t| t.casecmp(value).zero? } then true
    elsif %w[false 0 off no].any? { |t| t.casecmp(value).zero? } then false
    end
  end

  def self.validate(input, lax)
    return { [] => :type } unless input.is_a?(Hash)

    errors = nil
    id = integer(input["id"], lax)
    if id.nil? then (errors ||= {})[:id] = :type
    elsif id <= 0 then (errors ||= {})[:id] = :gt
    end
    name = string(input["name"], lax)
    if name.nil? then (errors ||= {})[:name] = :type
    elsif name.length < 1 || name.length > 50 then (errors ||= {})[:name] = :length
    elsif !name.frozen? then name = name.dup.freeze
    end
    email = string(input["email"], lax)
    if email.nil? then (errors ||= {})[:email] = :type
    elsif !EMAIL.match?(email) then (errors ||= {})[:email] = :pattern
    elsif !email.frozen? then email = email.dup.freeze
    end
    age = integer(input["age"], lax)
    if age.nil? then (errors ||= {})[:age] = :type
    elsif age.negative? || age > 150 then (errors ||= {})[:age] = :range
    end
    active = boolean(input["active"], lax)
    (errors ||= {})[:active] = :type if active.nil?
    input.each_key { |k| (errors ||= {})[k] = :extra unless KEYS.include?(k) } if input.size != 5
    errors || new(id, name, email, age, active)
  end
end

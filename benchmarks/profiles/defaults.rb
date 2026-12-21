# frozen_string_literal: true

# Profile "defaults": one required field, two optional fields and defaults, lax, string keys,
# undeclared keys forbidden.
#
#   id: Integer > 0 (required), role: String <= 10 chars (default "user"),
#   nick: String or nil (missing: nil), limit: Integer <= 100 or nil (missing: 10),
#   active: Boolean (default true)
module Profiles
  module Defaults
    GIVEN = %({"id":42,"role":"admin","nick":"ada","limit":50,"active":false})
    MISSING = %({"id":42})
    INVALID = %({"id":0,"role":"administrator","limit":500,"active":"maybe"})

    CASES = {
      "defaults lax valid (all given)" => [GIVEN, :ok],
      "defaults lax valid (defaults used)" => [MISSING, :ok],
      "defaults lax invalid" => [INVALID, :error]
    }.freeze

    module_function

    def cases(impl)
      call = public_send(impl)
      CASES.to_h { |name, (json, expected)| [name, [call, JSON.parse(json), expected]] }
    end

    def model
      klass = model_class
      ->(input) { klass.validate(input) }
    end

    # @return [Class] the compiled class (also for json.rb)
    def model_class
      klass = Class.new do
        include Adornment::Model[mode: :lax, extra: :forbid]
        Field(Integer, gt: 0)
        attr_reader :id
        Field(String, max_length: 10, default: "user")
        attr_reader :role
        Field(Adornment::Model::Optional[String], default: nil)
        attr_reader :nick
        Field(Adornment::Model::Optional[Integer], default: 10, le: 100)
        attr_reader :limit
        Field(Adornment::Model::Boolean, default: true)
        attr_reader :active
      end
      klass.__model_compile!
    end

    def dry
      types = Module.new { include Dry.Types() }
      struct = Class.new(Dry::Struct) do
        attribute :id, types::Integer
        attribute :role, types::String.default("user")
        attribute :nick, types::String.optional.default(nil)
        attribute :limit, types::Integer.optional.default(10)
        attribute :active, types::Bool.default(true)
      end
      schema = Dry::Schema.Params do
        config.validate_keys = true
        required(:id).filled(:integer, gt?: 0)
        optional(:role).filled(:string, max_size?: 10)
        optional(:nick).maybe(:string)
        optional(:limit).maybe(:integer, lteq?: 100)
        optional(:active).filled(:bool)
      end
      lambda do |input|
        result = schema.call(input)
        result.success? ? struct.new(result.to_h) : result
      end
    end

    def plain = ->(input) { PlainDefaults.validate(input) }
    def robust = ->(input) { PlainRobust::Defaults.validate(input) }
  end
end

# The hand-written baseline for the "defaults" profile (reuses PlainFlat's coercions).
class PlainDefaults
  attr_reader :id, :role, :nick, :limit, :active

  KEYS = %w[id role nick limit active].freeze

  def initialize(id, role, nick, limit, active)
    @id = id
    @role = role
    @nick = nick
    @limit = limit
    @active = active
    freeze
  end

  def self.validate(input)
    return { [] => :type } unless input.is_a?(Hash)

    errors = nil
    seen = 0
    id = input["id"]
    seen += 1 unless id.nil? && !input.key?("id")
    id = PlainFlat.integer(id, true)
    if id.nil? then (errors ||= {})[:id] = :type
    elsif id <= 0 then (errors ||= {})[:id] = :gt
    end
    role = input["role"]
    if role.nil? && !input.key?("role") then role = "user"
    else
      seen += 1
      role = PlainFlat.string(role, true)
      if role.nil? then (errors ||= {})[:role] = :type
      elsif role.length > 10 then (errors ||= {})[:role] = :max_length
      end
    end
    nick = input["nick"]
    if nick.nil? then seen += 1 if input.key?("nick")
    else
      seen += 1
      nick = PlainFlat.string(nick, true)
      (errors ||= {})[:nick] = :type if nick.nil?
    end
    limit = input["limit"]
    if limit.nil? then input.key?("limit") ? seen += 1 : limit = 10
    else
      seen += 1
      limit = PlainFlat.integer(limit, true)
      if limit.nil? then (errors ||= {})[:limit] = :type
      elsif limit > 100 then (errors ||= {})[:limit] = :le
      end
    end
    active = input["active"]
    if active.nil? && !input.key?("active") then active = true
    else
      seen += 1
      active = PlainFlat.boolean(active, true)
      (errors ||= {})[:active] = :type if active.nil?
    end
    input.each_key { |k| (errors ||= {})[k] = :extra unless KEYS.include?(k) } if seen != input.size
    return errors if errors

    role = role.dup.freeze unless role.frozen?
    nick = nick.dup.freeze unless nick.frozen?
    new(id, role, nick, limit, active)
  end
end

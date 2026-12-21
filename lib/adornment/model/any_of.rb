# frozen_string_literal: true

module Adornment
  module Model
    # A value of one of several types (Pydantic's union): `AnyOf[String, Integer]`.
    #
    #   Field AnyOf[String, Integer]                                       # "5" stays "5", 5 stays 5
    #   Field Optional[AnyOf[Boolean, String]], in: [true, false, "true", "false"]
    #   Field AnyOf[String, FilterOperators]                               # text, or an object
    #
    # The types are tried in order in strict mode, whatever the class's `mode:`, so a value is never
    # converted into another of the types; a nested class validates with its own `mode:`. `in:` is
    # the only constraint. A class cannot reach itself through an `AnyOf`.
    module AnyOf
      # The type as written: its member types, and keywords (an error).
      Type = Data.define(:members, :options) do
        # @return [String] `AnyOf[String, Integer]`
        def inspect = "AnyOf[#{[*members.map(&:inspect), *options.map { |k, v| "#{k}: #{v.inspect}" }].join(', ')}]"
        alias_method :to_s, :inspect
      end

      # Reads a value as the first member type that accepts it ({Coerce.for} gives it to the engines).
      class Reader
        # @param members [Array<TypeAdapter>]
        def initialize(members)
          @members = members
          freeze
        end

        # @return [Object] the value as that type stores it, or {INVALID}
        def coerce(value)
          @members.each do |member|
            result = member.validate(value)
            return result unless result.instance_of?(Failure)
          end
          INVALID
        end
      end

      # @param members [Array<Object>] two types or more
      # @return [Type] frozen
      def self.[](*members, **options) = Type.new(members: members.freeze, options: Frozen.copy(options))

      def self.inspect = "Adornment::Model::AnyOf"
    end
  end
end

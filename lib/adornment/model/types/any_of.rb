# frozen_string_literal: true

module Adornment
  module Model
    # A value of one of several types (a union): `AnyOf[String, Integer]`.
    #
    #   Field AnyOf[String, Integer]                                       # "5" stays "5", 5 stays 5
    #   Field Optional[AnyOf[Boolean, String]], in: [true, false, "true", "false"]
    #   Field AnyOf[String, FilterOperators]                               # text, or an object
    #
    # The types are tried in order in strict mode, whatever the class's `mode:`, so a value is never
    # converted into another of the types; one that is none of them is read as JSON writes them (text for a
    # Date, `1` for 1.0). A nested class validates with its own `mode:`. `in:` is
    # the only constraint. A class may reach itself through an `AnyOf`: its {AnyOf::Reader} counts the
    # depth, and `max_depth:` bounds it.
    module AnyOf
      # The type as written: its member types, and keywords (an error).
      Type = Data.define(:members, :options) do
        # @return [String] `AnyOf[String, Integer]`
        def inspect = "AnyOf[#{[*members.map(&:inspect), *options.map { |k, v| "#{k}: #{v.inspect}" }].join(', ')}]"
        alias_method :to_s, :inspect
      end

      # @param members [Array<Object>] two types or more
      # @return [Type] frozen
      def self.[](*members, **options) = Type.new(members: members.freeze, options: Frozen.copy(options))

      def self.inspect = "Adornment::Model::AnyOf"
    end
  end
end

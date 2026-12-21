# frozen_string_literal: true

module Adornment
  module Model
    # The nullable type: `Optional[T]`, a `T` or `nil`. Nullability is the type's; whether the key
    # may be missing is the field's (`default:`): a field of `Optional[T]` without a default is
    # still required, as in Pydantic v2.
    #
    #   Field Optional[String], min_length: 1           # required, nil allowed
    #   Field Optional[String], default: nil            # may be missing, nil allowed
    #   Field List[Optional[String], min_length: 1]     # items may be nil
    #
    # `Optional` is transparent to keyword arguments: they constrain the type it wraps, and apply
    # only to values that are not nil. `Optional[...]` only records what it is given; {Field}
    # checks it, so every error names the field's location.
    module Optional
      # A nullable type as written: its type (or {NONE}), further positional arguments, keywords
      # (both errors).
      Type = Data.define(:item, :extra, :options) do
        # @return [String] `Optional[String]`
        def inspect
          args = [item.equal?(NONE) ? nil : item.inspect, *extra.map(&:inspect), *options.map { |k, v| "#{k}: #{v.inspect}" }]
          "Optional[#{args.compact.join(', ')}]"
        end
        alias_method :to_s, :inspect
      end

      # The type of `Optional[]`, given nothing.
      NONE = Object.new
      def NONE.inspect = "(none)"
      NONE.freeze

      # @param item [Class, Module, List::Type] the type that may be nil
      # @return [Type] frozen
      def self.[](item = NONE, *extra, **options) = Type.new(item: item, extra: extra.freeze, options: Frozen.copy(options))

      def self.inspect = "Adornment::Model::Optional"
    end
  end
end

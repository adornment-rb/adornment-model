# frozen_string_literal: true

module Adornment
  module Model
    # The list type: `List[item, **constraints]`. Keyword arguments constrain the type immediately
    # to their left: inside `List[...]` they constrain each item; a list's own constraints
    # (`min_items:`, `max_items:`) go on whatever holds the list, the enclosing `List[...]` or the
    # `Field`.
    #
    #   Field List[String, min_length: 1, pattern: RE], min_items: 1, max_items: 10
    #   Field List[Address, validate: :deliverable]                     # an item validator
    #   Field List[List[Integer, gt: 0], max_items: 3], max_items: 100  # a list of lists
    #
    # `validate:` names singleton methods (`def self.deliverable(item)`), run on each item that
    # passed its checks (see {Validates} for the contract). `List[...]` only records what it is
    # given; {Field} checks it, so every error names the field's location.
    module List
      # A list type as written: its item type (a type, another {Type}, or {NONE} when none was
      # given), any further positional arguments (an error), and the item's keywords.
      Type = Data.define(:item, :extra, :options) do
        # @return [String] `List[String, min_length: 1]`
        def inspect
          args = [item.equal?(NONE) ? nil : item.inspect, *extra.map(&:inspect), *options.map { |k, v| "#{k}: #{v.inspect}" }]
          "List[#{args.compact.join(', ')}]"
        end
        alias_method :to_s, :inspect
      end

      # The item of `List[]`, given nothing.
      NONE = Object.new
      def NONE.inspect = "(none)"
      NONE.freeze

      ARRAY_SIZE = ::Array.instance_method(:size)
      private_constant :ARRAY_SIZE

      # @param item [Class, Module, Type] the item type
      # @param options [Hash] the item's constraints, and `validate:`
      # @return [Type] frozen
      def self.[](item = NONE, *extra, **options) = Type.new(item: item, extra: extra.freeze, options: Frozen.copy(options))

      # A list's size, read with Array's own method: an Array subclass's `size` never runs (the
      # size constraints are checked before a subclass is copied).
      # @param list [Array]
      # @return [Integer]
      def self.size(list) = ARRAY_SIZE.bind_call(list)

      def self.inspect = "Adornment::Model::List"
    end
  end
end

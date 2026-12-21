# frozen_string_literal: true

module Adornment
  module Model
    # The type that accepts every value, nil included (Pydantic's `Any`): no type check, no
    # coercion, no constraints. `Field Any`, `List[Any]`. The value is stored as a deeply frozen
    # copy ({Frozen}); `to_h` dumps the model instances inside it by their own class.
    #
    #   Field Any                     # required, any value (nil too)
    #   Field Any, default: nil       # may be missing
    #   Field List[Any], max_items: 10
    module Any
      def self.inspect = "Any"
      def self.to_s = "Any"
    end
  end
end

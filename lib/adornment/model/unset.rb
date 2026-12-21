# frozen_string_literal: true

module Adornment
  module Model
    # The default of a field whose absence means something other than nil (Pydantic's `MISSING`):
    #
    #   Field Optional[String], default: Unset
    #   attr_reader :break_start    # nil: clear it; Unset: the client did not send it
    #
    # The reader answers `Unset` itself; `to_h`, `to_wire`, `to_json` and `validate_to_h` leave the
    # field out, and JSON Schema documents it as optional, without a default.
    module Unset
      def self.inspect = "Unset"
      def self.to_s = "Unset"
      freeze
    end
  end
end

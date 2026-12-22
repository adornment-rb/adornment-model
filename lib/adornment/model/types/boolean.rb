# frozen_string_literal: true

module Adornment
  module Model
    # The field type of `true` / `false`: `Field(Boolean)` in a Model class body.
    module Boolean
      def self.inspect = "Boolean"
      def self.to_s = "Boolean"
    end
  end
end

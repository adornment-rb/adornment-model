# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # One field of the class, at its index in declaration order (`v<index>` is its local variable).
        # @api private
        Plan = Data.define(:index, :field) do
          def name = field[:name]
          def type = field[:type]
          def key = IR.key(field)
          # The Strings it is read under in an application's Hash ({Attributes}).
          def keys = [key, name.name].uniq
          # Its custom validators ({Validates}), or nil.
          def validators = field[:validators]
          def var = "v#{index}"

          # Whether a missing key gives a default. `default: nil` needs no code: the local is nil already.
          def default? = factory? || (field.key?(:default) && !field[:default].nil?)
          def factory? = field.key?(:default_factory)
          def default = factory? ? field[:default_factory] : field[:default]
          def required? = !factory? && !field.key?(:default)
        end
      end
    end
  end
end

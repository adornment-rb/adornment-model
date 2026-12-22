# frozen_string_literal: true

module Adornment
  module Model
    # The type itself is in types/any_of.rb.
    module AnyOf
      # Reads a value as the first member type that accepts it ({Coerce.for} gives it to the engines).
      class Reader
        # An `AnyOf`'s node => its reader, so that every method generated for a class shares one. Held
        # weakly: the generated methods keep the reader, and one that nothing keeps is built again.
        BUILT = ObjectSpace::WeakMap.new
        private_constant :BUILT

        # @param node [Hash] an `AnyOf`'s IR node
        # @return [Reader] of its members, each in strict mode
        def self.of(node) = BUILT[node] ||= new(node, :declared)

        # @param node [Hash]
        # @param casing [Symbol] one of {Casing::STYLES}
        def initialize(node, casing)
          @node = node
          @members = node[:members].map { |member| Engine.value_validator(member, mode: :strict, casing: casing) }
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

        # @param casing [Symbol] one of {Casing::STYLES}
        # @return [Reader] the same members, their model classes in `casing`
        def in_casing(casing) = Reader.new(@node, casing)
      end
    end
  end
end

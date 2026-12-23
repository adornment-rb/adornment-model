# frozen_string_literal: true

module Adornment
  module Model
    # The type itself is in types/any_of.rb.
    module AnyOf
      # Reads a value as the first member type that accepts it ({Coerce.for} gives it to the engines).
      #
      # A class may reach itself through a member (`Field AnyOf[Integer, Expr]` in `Expr`, or a list of it).
      # Each member is validated on its own, from depth 0, so the engines' count of nested classes never
      # sees such a cycle: the reader counts it. How many of these readers are inside one another is kept
      # per Fiber (a stack is a Fiber's), and a value nested deeper than the smallest `max_depth:` of the
      # recursive classes among the members is refused like any value no member accepts. Readers whose
      # members cannot come back to a class cost nothing more.
      class Reader
        # An `AnyOf`'s node => its reader, so that every method generated for a class shares one. Held
        # weakly: the generated methods keep the reader, and one that nothing keeps is built again.
        BUILT = ObjectSpace::WeakMap.new
        # The Fiber-local count of readers inside one another.
        DEPTH = :__adornment_model_any_of_depth
        private_constant :BUILT, :DEPTH

        # @param node [Hash] an `AnyOf`'s IR node
        # @return [Reader] of its members, each in strict mode
        def self.of(node) = BUILT[node] ||= new(node, :declared)

        # @param node [Hash]
        # @param casing [Symbol] one of {Casing::STYLES}
        def initialize(node, casing)
          @node = node
          @members = node[:members].map { |member| Engine.value_validator(member, mode: :strict, casing: casing) }
          recursive = node[:members].flat_map { |member| IR.classes(member, members: true) }.uniq.select { |klass| IR.recursive?(klass, members: true) }
          @max_depth = recursive.map { |klass| klass.model_config.max_depth }.min
          freeze
        end

        # @return [Object] the value as that type stores it, or {INVALID}
        def coerce(value)
          return read(value) unless @max_depth

          fiber = ::Thread.current # its [] and []= are the current Fiber's
          depth = fiber[DEPTH] || 0
          return INVALID if depth > @max_depth

          fiber[DEPTH] = depth + 1
          begin
            read(value)
          ensure
            fiber[DEPTH] = depth
          end
        end

        # @param casing [Symbol] one of {Casing::STYLES}
        # @return [Reader] the same members, their model classes in `casing`
        def in_casing(casing) = Reader.new(@node, casing)

        private

        def read(value)
          @members.each do |member|
            result = member.validate(value)
            return result unless result.instance_of?(Failure)
          end
          INVALID
        end
      end
    end
  end
end

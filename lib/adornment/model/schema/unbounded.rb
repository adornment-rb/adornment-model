# frozen_string_literal: true

module Adornment
  module Model
    module Schema
      # The warning about a `pattern:` that can backtrack with no time limit.
      # @api private
      module Unbounded
        # Declarations already warned about, by the identity of their location String: a subclass
        # compiling an inherited field shares it, a new declaration on the same line (a loop) does not.
        WARNED = ObjectSpace::WeakMap.new
        private_constant :WARNED

        class << self
          # Warns, once per declaration and pointing at its `Field(...)` line, and says how to bound it.
          # @param node [Hash] an IR type node
          # @param label [String] what has the type: `User#name`
          # @param location [String, nil] "path:line" of its declaration
          # @return [void]
          def warn(node, label, location)
            regexp, depth = find(node)
            return if regexp.nil? || (location && WARNED.key?(location))

            WARNED[location] = true if location
            Kernel.warn("#{"#{location}: " if location}warning: #{label}#{' (each item)' * depth}: pattern #{regexp.inspect} can backtrack " \
                        "catastrophically and has no timeout. Bound it with Regexp.new(source, timeout: seconds), " \
                        "Adornment::Model[pattern_timeout: seconds], or Regexp.timeout set before DTO classes compile.")
          end

          private

          # @return [Array(Regexp, Integer), nil] the first pattern in a type that can backtrack with no
          #   time limit, and how many lists and maps it is inside
          def find(node, depth = 0)
            regexp = node[:constraints][:pattern]
            return [regexp, depth] if regexp && Constraints.unbounded?(regexp)

            depth += 1 unless node[:kind] == :any_of
            IR.inner(node, members: true).each do |inner|
              found = find(inner, depth)
              return found if found
            end
            nil
          end
        end
      end
    end
  end
end

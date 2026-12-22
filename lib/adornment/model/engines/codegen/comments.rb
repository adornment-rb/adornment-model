# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # The comments of the generated source, by this gem's own names only (kinds and option names): never
        # a declared value, nor a type's own `inspect`.
        # @api private
        module Comments
          class << self
            # `tags: list (max_items items(string min_length) default)`: a field, and what its type has.
            # @param plan [Plan]
            def field(plan)
              type = plan.type
              notes = [*constraints(type), *inside(type)]
              notes << (plan.required? ? :nullable : :optional) if type[:nullable] && type[:kind] != :any
              notes << (plan.factory? ? :default_factory : :default) if plan.default?
              notes << :validators if plan.validators
              "#{plan.name}: #{type[:kind]}#{" (#{notes.join(', ')})" unless notes.empty?}"
            end

            # `string min_length nullable`: a type and what it has.
            # @param node [Hash] an IR type node
            def type(node)
              notes = [*constraints(node), *inside(node)]
              notes << :validators unless node[:validators].empty?
              notes << :nullable if node[:nullable] && node[:kind] != :any
              [node[:kind], *notes].join(" ")
            end

            private

            def constraints(node) = Conditions::CONSTRAINTS.keys.select { |option| node[:constraints].key?(option) }

            def inside(node)
              case node[:kind]
              when :list then ["items(#{type(node[:item])})"]
              when :map then ["keys(#{type(node[:key])}) values(#{type(node[:value])})"]
              end
            end
          end
        end
      end
    end
  end
end

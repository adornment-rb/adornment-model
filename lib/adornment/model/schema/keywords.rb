# frozen_string_literal: true

require "did_you_mean"

module Adornment
  module Model
    module Schema
      # Checks the keywords written beside a type: that the type takes them ({Constraints::KINDS}) and
      # that their values are of the right kind. For one in the wrong place, the error says where it goes.
      # @api private
      module Keywords
        # Keywords that are not constraints: where they go, when given in the wrong place.
        NOT_CONSTRAINTS = [:default, :validate, :format, :key, *Documentation::KEYWORDS].freeze
        # A type that holds others => what it is called, what it holds, and the bounds of its size.
        CONTAINERS = { list: %i[list items min_items max_items], map: %i[map values min_entries max_entries] }.freeze
        private_constant :CONTAINERS

        class << self
          # @param type [Object] as written, for the message
          # @param kind [Symbol]
          # @param option [Symbol] the keyword
          # @param value [Object]
          # @return [void]
          # @raise [DefinitionError] for a keyword the kind does not take, or a value of the wrong kind
          def check(type, kind, option, value)
            raise DefinitionError, misplaced(type, kind, option) unless takes?(kind, option)

            accepted = Constraints.value_of(kind, option)
            raise DefinitionError, "#{option}: must be #{accepted.expected}, got #{value.inspect}" unless accepted.check.call(value)

            check_in(type, kind, value) if option == :in
          end

          # The keywords beside a `List[...]` or `Map[...]`: its own, or ones meant for what it holds.
          # @param type [List::Type, Map::Type]
          # @param kind [Symbol] `:list` or `:map`
          # @param inner [Hash] the node of its items or values
          # @param constraints [Hash]
          # @return [void]
          # @raise [DefinitionError]
          def check_container(type, kind, inner, constraints)
            name, held, min, max = CONTAINERS.fetch(kind)
            constraints.each do |option, value|
              if !takes?(kind, option) && (takes?(inner[:kind], option) || (option == :format && Temporal::KINDS.include?(inner[:kind])))
                moved = type.with(options: type.options.merge(option => value))
                raise DefinitionError, "#{option}: applies to the #{held}, not the #{name}; did you mean #{moved.inspect}?"
              end

              check(type, kind, option, value)
            end
            return unless constraints.key?(min) && constraints.key?(max) && constraints[min] > constraints[max]

            raise DefinitionError, "#{min}: #{constraints[min]} is greater than #{max}: #{constraints[max]}"
          end

          # @param option [Symbol]
          # @return [String, nil] for what is no keyword of any type: that, and the one it may be meant for
          def unknown(option)
            known = Constraints::OPTIONS.keys + NOT_CONSTRAINTS
            return if known.include?(option)

            suggestion = DidYouMean::SpellChecker.new(dictionary: known.map(&:to_s)).correct(option.to_s).first
            "unknown keyword #{option}:#{"; did you mean #{suggestion}:?" if suggestion}"
          end

          # @param type [Object] the field's type
          # @return [String] where a `validate:` given to Field goes
          def misplaced_validate(type)
            where = case type
                    when List::Type then "inside List[...] (for each item)"
                    when Map::Type then "inside Map[...] (for each value) or Key[...] (for each key)"
                    else "only inside List[...] or Map[...] (for each item, value or key)"
                    end
            "validate: goes #{where}; for the whole field, write Validates(:name) above a validator method"
          end

          private

          def takes?(kind, option) = Constraints::KINDS.fetch(kind).options.include?(option)

          def check_in(type, kind, members)
            text = Constraints::KINDS.fetch(kind).text
            wrong = members.reject { |member| Constraints.member?(kind, member) && (!text || Text.valid?(member)) }
            raise DefinitionError, "in: members must be #{type.inspect} values, got #{wrong.map(&:inspect).join(', ')}" unless wrong.empty?

            # Members as the stored Set compares them (eql?): a repeated one would be stored once
            # but shown twice.
            repeated = members.tally.select { |_, count| count > 1 }.keys
            raise DefinitionError, "in: lists #{repeated.map(&:inspect).join(', ')} more than once" unless repeated.empty?
          end

          # Why `option` does not apply here: it belongs to another kind, or it is no keyword at all.
          def misplaced(type, kind, option)
            name = { list: "List", map: "Map", any_of: "AnyOf" }.fetch(kind) { type.inspect }
            return "#{option}: applies to List, not #{name}; it goes on a List[...] or on a Field whose type is a List" if takes?(:list, option)
            if takes?(:map, option)
              return "#{option}: applies to Map, not #{name}; it goes where the map is used: on the Field, or in the List[...] or Map[...] that holds it"
            end

            unknown(option) || begin
              allowed = Constraints::KINDS.fetch(kind).options.map { |each| "#{each}:" }
              "#{option}: is not a constraint of #{name} fields (allowed: #{allowed.empty? ? 'none' : allowed.join(', ')})"
            end
          end
        end
      end
    end
  end
end

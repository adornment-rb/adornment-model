# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # One generated method: its name (a nested class's value goes through the method of the same name),
        # whether its input is trusted (what JSON.parse returned: no subclass can be in it), and whether it
        # returns a Hash (`dump`) instead of the instance.
        # @api private
        EntryPoint = Data.define(:name, :trusted, :dump)

        # Where a value is while its code is written: the local variable holding it, and what its errors
        # are put under. An emitter gets a type and a place, and makes the places of the values inside.
        #
        #   field 0                  v0      top level: errors have the field's own path
        #   an item of its list      x0      under `i0`
        #   an item of that item     x0_2    under `i0`, then `i0_2`
        # @api private
        Place = Data.define(:entry, :field, :path, :role, :levels, :var) do
          # @!attribute [r] entry
          #   @return [EntryPoint] the method being written
          # @!attribute [r] field
          #   @return [Integer] the field's index in the class
          # @!attribute [r] path
          #   @return [Array<Symbol>] the field's error path, frozen
          # @!attribute [r] role
          #   @return [Symbol] `:field`, `:key` (a map's key), or `:item` (a list's item, a map's value, or a
          #     value outside any class)
          # @!attribute [r] levels
          #   @return [Array<String>] the code of the index at each list or map the value is in: `["i0", "i0_2"]`
          # @!attribute [r] var
          #   @return [String] its local variable

          # @return [Place] a field's value
          def self.field(entry, index, path) = new(entry: entry, field: index, path: path, role: :field, levels: [], var: "v#{index}")

          # @return [Place] a value outside any class
          def self.value(entry) = new(entry: entry, field: 0, path: EMPTY_PATH, role: :item, levels: [], var: "v0")

          # The place of an item (or a map's value) of the list (or map) here.
          # @param index [String] the code of its index
          def item(index) = with(role: :item, levels: [*levels, index], var: local("x"))
          # The place of a key of the map here.
          def key(index) = with(role: :key, levels: [*levels, index], var: local("k"))

          # A local variable of the loop over the values inside: `i0`, `i0_2` one level down.
          def local(letter) = levels.empty? ? "#{letter}#{field}" : "#{letter}#{field}_#{depth + 1}"
          def locals(*letters) = letters.map { |letter| local(letter) }

          def depth = levels.size
          def field? = role == :field
          def key? = role == :key
          def trusted? = entry.trusted
          def dump? = entry.dump

          # The path of the value's own errors, before they are put under its lists and maps.
          def own_path
            if levels.empty? then path
            elsif key? then Model::Map::KEY_PATH
            else EMPTY_PATH
            end
          end

          # What its values are filed under in the {Table}.
          def scope
            if field? then [:field, field]
            elsif key? then [:key, field, depth]
            else [:item, *position]
            end
          end

          # What its errors are filed under in the {Table}.
          def error_key
            if levels.empty? then [:error, field]
            elsif key? then [:key_error, field, depth]
            else [:item_error, *position]
            end
          end

          private

          def position = depth == 1 ? [field] : [field, depth]
        end

        # The path of an error of the value itself. One object, so that a table has it once.
        EMPTY_PATH = [].freeze
      end
    end
  end
end

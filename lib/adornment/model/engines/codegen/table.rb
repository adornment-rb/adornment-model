# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # The values one generated source refers to (errors, paths, sets, regexps, defaults, coercers,
        # classes): one Array, a constant of the class ({Part#table}), read as `MODEL_T[index]`.
        #
        # Each value has a key (`[:error, 0, :int_type]`), and the indexes follow the keys, not the order the
        # code is written in: {#ref} gives a placeholder, and {#number} replaces them all at the end.
        # @api private
        class Table
          # @param name [Symbol] the constant
          def initialize(name)
            @name = name
            @memo = {}
            @values = []
            @ids = {}.compare_by_identity
            @sort_keys = []
          end

          # The value of a key, built once: the methods of one source share a field's path, errors and
          # constraint values.
          def once(*key) = @memo.fetch(key) { @memo[key] = yield }

          # The code of a reference to the value of a key, which the block builds. A value has one index,
          # its smallest key's.
          # @return [String] a placeholder until {#number}
          def ref(*key, &)
            value = once(*key, &)
            id = @ids[value] ||= (@values << value).size - 1
            # The field's index first, so that a field's values stay together.
            sort_key = [key.find { |part| part.is_a?(Integer) } || -1, key.inspect]
            @sort_keys[id] = sort_key if @sort_keys[id].nil? || (sort_key <=> @sort_keys[id]).negative?
            "MODEL_T[ref#{id}]"
          end

          # @param source [String]
          # @return [String] the source with its indexes in place of the placeholders
          def number(source)
            index = order.each_with_index.to_h
            source.gsub(/MODEL_T\[ref(\d+)\]/) { "#{@name}[#{index.fetch(Regexp.last_match(1).to_i)}]" }
          end

          # @return [Array] the values by their index, frozen
          def to_a = order.map { |id| @values[id] }.freeze

          private

          def order = @values.each_index.sort_by { |id| @sort_keys[id] }
        end
      end
    end
  end
end

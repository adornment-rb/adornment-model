# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # A map: the Hash check and its size, before any entry is looked at, then one loop over the entries in
        # input order. An entry's key and value are each written by their own type's emitter.
        #
        # The entries go into a new Hash; the caller's is kept when it is a frozen plain Hash and nothing
        # changed. A dump always gives the new one, not frozen.
        # @api private
        class MapEmitter < Emitter
          def emit(node, at)
            branches do
              allow_nil(node, at)
              check(at, "!(::Hash === #{at.var})", :dict_type)
              constraints(node, at)
              otherwise { entries(node, at) }
            end
          end

          private

          def entries(node, map)
            keys, values, out, changed, index, size = map.locals("ks", "vs", "h", "c", "i", "n")
            # Read with Hash's own methods, never a subclass's.
            line "#{keys} = MODEL_MAP.keys(#{map.var})"
            line "#{values} = MODEL_MAP.values(#{map.var})"
            line "#{out} = {}"
            line "#{changed} = !MODEL_MAP.reusable?(#{map.var})"
            line "#{index} = 0"
            line "#{size} = #{keys}.size"
            block("while #{index} < #{size}") do
              entry(node, map)
              line "#{index} += 1"
            end
            line "#{map.var} = #{map.dump? ? out : "#{changed} ? #{out}.freeze : #{map.var}"}"
          end

          # One entry: its key, its value, and both into the new Hash.
          def entry(node, map)
            keys, values, out, changed, index, given, before = map.locals("ks", "vs", "h", "c", "i", "g", "e")
            given_value = "#{values}[#{index}]"
            # Errors are put under the key as given.
            key = map.key("MODEL_MAP.at(#{given})")
            item = map.item("MODEL_MAP.at(#{given})")

            line "#{before} = #{ERROR_COUNT}" # first: no constant may follow it ({Emitter})
            line "#{key.var} = #{given} = #{keys}[#{index}]"
            line "#{key.var} = MODEL_CASING.read_key(#{key.var}) # into snake_case" if part.input_casing && !map.dump?
            line "#{item.var} = #{given_value}"
            value(node[:key], key)
            custom_validators(node[:key], key, before)
            # Two keys may be one once converted. Only a key without an error of its own is asked.
            block("if (#{ERROR_COUNT}) == #{before} && #{out}.key?(#{key.var})") { record(error(key, :duplicate_key), :duplicate_key) }
            value_in_place(node[:value], item)
            custom_validators(node[:value], item, before)
            line "#{changed} = true unless #{key.var}.equal?(#{given}) && #{item.var}.equal?(#{given_value})"
            line "#{out}[#{key.var}] = #{item.var}"
          end
        end
      end
    end
  end
end

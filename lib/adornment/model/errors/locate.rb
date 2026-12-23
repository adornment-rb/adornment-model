# frozen_string_literal: true

module Adornment
  module Model
    # Reading an error's {Error#input}: its path walked into the input, guided by the class's IR,
    # so each step knows what it is in (a field of a class, a list, a map). No method of the input
    # runs: Hashes are read with Hash's own `fetch` and, when that finds nothing, by walking their pairs
    # with Hash's own `each_pair` (never a default proc, never a subclass's `[]`, no key of the input asked
    # for its hash), Arrays with Array's own `[]`. Only the input of
    # `validate_attributes` is read as it was then ({Attributes}): its readers run again.
    # @api private
    module Locate
      EACH_PAIR = ::Hash.instance_method(:each_pair)
      FETCH = ::Hash.instance_method(:fetch)
      ARRAY_AT = ::Array.instance_method(:[])
      private_constant :EACH_PAIR, :FETCH, :ARRAY_AT

      # A pair not found.
      ABSENT = Object.new.freeze

      class << self
        # @param root [Object] the input
        # @param model [Class, Hash, nil] the class that validated the input, or the type node a
        #   {TypeAdapter} validated it with
        # @param keys [Symbol] `:string`, `:symbol`, `:attributes` ({Attributes}), or a casing
        #   ({Casing::RENAMING}: String keys in it)
        # @param path [Array]
        # @param code [Symbol]
        # @return [Object] the value at `path` (see {Error#input}); nil when the path does not lead
        #   anywhere in the input
        def input(root, model, keys, path, code)
          return root if path.empty?
          return nil unless model

          node = root
          type = ::Hash === model ? model : { kind: :dto, class: model }
          last = path.size - 1
          path.each_with_index do |element, i|
            # A map key's own error: the key, as the path holds it (as the input gave it).
            return Input::OtherKey === element ? element.key : element if i < last && Map::KEY.equal?(path[i + 1])

            case type[:kind]
            when :dto
              return nil unless ::Hash === node || keys == :attributes

              if i == last && code == :extra_forbidden
                found = pair(node, element)
              else
                fields = Casing::RENAMING.include?(keys) ? Casing.ir(type[:class], keys)[:fields] : type[:class].schema[:fields]
                field = fields.find { |f| IR.step(f).equal?(element) } or return nil
                found = member(node, field, keys)
                return(i == last && code == :missing ? node : nil) if ABSENT.equal?(found)

                type = field[:type]
              end
            when :list
              node = Attributes.list(node) if keys == :attributes
              return nil unless ::Array === node && ::Integer === element

              found = ARRAY_AT.bind_call(node, element)
              type = type[:item]
            when :map
              return nil unless ::Hash === node

              found = pair(node, Input::OtherKey === element ? element.key : element)
              type = type[:value]
            else
              return nil
            end
            return nil if ABSENT.equal?(found)

            node = found
          end
          node
        end

        private

        # A field's value in what its class was given, or {ABSENT}.
        def member(node, field, keys)
          return pair(node, keys == :symbol ? field[:name] : IR.key(field)) unless keys == :attributes

          found = Attributes.attribute(node, field)
          Unset.equal?(found) ? ABSENT : found
        end

        # The value of `key` in `hash`, or {ABSENT}. A String, Symbol or Integer key is looked up first, as
        # the engines read a plain Hash: one step, whatever the size of the Hash (an input with thousands of
        # errors under one Hash reads each of them). Only the path's own key is hashed and compared, never a
        # key of the input. When the lookup finds nothing (a Hash that compares by identity, a key that is a
        # String subclass, any other key), every pair is visited: the last one whose key is `key` (equal
        # Strings compared as plain copies, anything else by identity), as {Input.plain} would read it.
        def pair(hash, key)
          if (::String === key && key.instance_of?(::String)) || ::Symbol === key || ::Integer === key
            found = FETCH.bind_call(hash, key, ABSENT)
            return found unless ABSENT.equal?(found)
          end
          scan(hash, key)
        end

        def scan(hash, key)
          found = ABSENT
          EACH_PAIR.bind_call(hash) do |k, v|
            same = if ::String === key then ::String === k && ::String.new(k) == key
                   else k.equal?(key)
                   end
            found = v if same
          end
          found
        end
      end
    end
  end
end

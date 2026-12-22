# frozen_string_literal: true

module Adornment
  module Model
    # What `validate_attributes` reads: an application object (an ORM row, a Struct, any object with
    # readers) or a Hash, in place of the String-keyed Hash `validate` takes.
    #
    # - An object gives a field by its public reader (`user.name`). One without the reader lacks the field.
    # - A Hash gives it under its Ruby name as a Symbol, else under its key or its Ruby name as a String.
    # - A field that is {Unset} is not there, like a missing key.
    # - The values of model classes are read the same way, inside lists and maps too. A list may be any
    #   object with `to_ary` (a loaded ORM association). An instance of the declared class stays as it is.
    # - Only declared fields are read, so `extra: :forbid` finds nothing to refuse.
    # - What is inside an `Any` or an `AnyOf` is validated as given.
    #
    # {.read} says all this in one place, and is what engines use by default ({.validate}). Codegen and the
    # rules engine generate methods that read and validate in one pass, with the same results.
    # @api private
    module Attributes
      TRANSFORM_VALUES = ::Hash.instance_method(:transform_values)
      # The types with something to read inside.
      NESTED = %i[dto list map].freeze
      private_constant :TRANSFORM_VALUES, :NESTED

      class << self
        # `validate_attributes` (or `_to_h`, `_to_wire`) for any engine: reads, then validates.
        # @param klass [Class]
        # @param method [Symbol] the class's validator of String keys
        # @param input [Object]
        # @param depth [Array(Integer)] of a recursive class, whose validators take it
        # @return [Object] what the validator returns; its Failure holds `input` itself
        def validate(klass, method, input, *depth)
          result = klass.__send__(method, read(klass, input, *depth), *depth)
          result.instance_of?(Failure) ? Failure.new(result.nodes, input, klass, :attributes) : result
        end

        # @param klass [Class] a compiled class
        # @param input [Object]
        # @param depth [Integer] how deep in a recursive class the input is
        # @return [Hash{String => Object}, Object] what `klass` validates; a value that has no
        #   attributes, or is nested deeper than `max_depth:`, as it is (the validator refuses it)
        def read(klass, input, depth = 0)
          ir = klass.schema
          return input if klass === input || value?(input) || depth > ir[:config][:max_depth]

          out = {}
          ir[:fields].each do |field|
            found = attribute(input, field)
            out[IR.key(field)] = inside(field[:type], found, ir, depth) unless Unset.equal?(found)
          end
          out
        end

        # Whether it is plain data that no field can be read from.
        def value?(input)
          case input
          when nil, true, false, ::String, ::Symbol, ::Numeric, ::Array then true
          else false
          end
        end

        # @return [Array, Object] what a list field holds, as an Array when it is one or converts to one
        def list(value) = ::Array === value || !value.respond_to?(:to_ary) ? value : value.to_ary || value

        # @param field [Hash] of the class's {IR}
        # @return [Object] the field's value, or {Unset}
        def attribute(input, field)
          name = field[:name]
          return input.respond_to?(name) ? input.public_send(name) : Unset unless ::Hash === input

          [name, IR.key(field), name.name].each do |key|
            found = input.fetch(key, Unset)
            return found unless Unset.equal?(found)
          end
          Unset
        end

        private

        # @param ir [Hash] of the class the value is in
        def inside(type, value, ir, depth)
          return value if nil.equal?(value) # (a null object says it is nil)

          case type[:kind]
          when :dto then read(type[:class], value, ir[:recursive] && type[:class].schema[:recursive] ? depth + 1 : 0)
          when :list
            value = list(value)
            return value unless ::Array === value && NESTED.include?(type[:item][:kind])

            ::Array.new(value).map { |item| inside(type[:item], item, ir, depth) }
          when :map
            return value unless ::Hash === value && NESTED.include?(type[:value][:kind])

            TRANSFORM_VALUES.bind_call(value) { |item| inside(type[:value], item, ir, depth) }
          else value
          end
        end
      end
    end
  end
end

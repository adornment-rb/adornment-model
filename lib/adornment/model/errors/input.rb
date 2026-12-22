# frozen_string_literal: true

module Adornment
  module Model
    # Inputs the generated fast path cannot read with `input[key]`.
    # @api private
    module Input
      EACH_PAIR = ::Hash.instance_method(:each_pair)
      private_constant :EACH_PAIR

      # A key that is neither a String nor a Symbol, kept by identity: it can never be a field, and
      # its own `hash` is never called again.
      class OtherKey
        attr_reader :key

        def initialize(key)
          @key = key
          freeze
        end

        # Equal when wrapping the very same object (error paths compare); never calls the key.
        def ==(other) = other.instance_of?(OtherKey) && other.key.equal?(@key)
        alias eql? ==
        def hash = [OtherKey, @key.__id__].hash
      end

      # @param input [Hash] a Hash subclass, or a Hash with a default, a default proc or identity keys
      # @return [Hash] a plain Hash with the same pairs. Hash's own `each_pair` walks it (not a
      #   subclass's, and the default proc is never called); String keys are copied as plain
      #   Strings and Symbols kept (both hashed in C); any other key is wrapped in an {OtherKey}.
      def self.plain(input)
        out = {}
        EACH_PAIR.bind_call(input) do |key, value|
          plain = if ::String === key then Coerce.plain(key)
                  elsif ::Symbol === key then key
                  else OtherKey.new(key)
                  end
          out[plain] = value
        end
        out
      end
    end

    # `extra: :forbid`, after the generated code counted fewer declared keys than the input has.
    # @api private
    module Extra
      # A key that is not a String or a Symbol is undeclared without being hashed again (its own
      # `hash` may raise); a String subclass key is looked up as a plain copy.
      # @param input [Hash]
      # @param known [Set] the declared keys, in the key style of the caller
      # @param errors [Array, nil]
      # @return [Array] `errors` (created when nil) with one {ExtraKey} per undeclared key
      def self.forbid(input, known, errors)
        input.each_key do |key|
          declared = if ::String === key then known.include?(Coerce.plain(key))
                     elsif ::Symbol === key then known.include?(key)
                     else false
                     end
          (errors ||= []) << ExtraKey.new(Input::OtherKey === key ? key.key : key) unless declared
        end
        errors
      end
    end
  end
end

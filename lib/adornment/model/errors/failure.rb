# frozen_string_literal: true

module Adornment
  module Model
    # What `validate` returns for invalid input. The list of errors is the primary API:
    # `errors` maps to a 422 body's `detail` and JSON:API's `errors`; `to_h` keys them by path.
    # It keeps a reference to the input (never a copy), from which each error's `input` is read.
    class Failure
      # @api private
      # @return [Array<Error, Nested, ExtraKey>] frozen, as the generated code appended them
      attr_reader :nodes
      # @return [Object] the input as given to `validate` (the parsed document for `validate_json`,
      #   the source for a JSON error)
      attr_reader :input

      # @param nodes [Array<Error, Nested, ExtraKey>] frozen by this constructor
      # @param input [Object] what was validated
      # @param model [Class, Hash, nil] the class that validated it (its IR guides {#input_at}),
      #   or the type node of a {TypeAdapter}
      # @param keys [Symbol] the key style it was read in, `:string` or `:symbol`, the casing
      #   ({Casing::RENAMING}) of its String keys, or `:attributes` ({Attributes})
      def initialize(nodes, input = nil, model = nil, keys = :string)
        @nodes = nodes.freeze
        @input = input
        @model = model
        @keys = keys
        freeze
      end

      # @return [true]
      def failure? = true

      # Every error, in input order (fields as declared, nested errors at their field, then
      # undeclared keys), each able to read its {Error#input}. Built on each call.
      # @return [Array<Error>] frozen
      def errors = Failure.flatten(@nodes, nil, [], self).freeze

      # @api private
      # @param error [Error] one of {#errors}
      # @return [Object] the value at the error's path (see {Error#input})
      def input_at(error) = Locate.input(@input, @model, @keys, error.path, error.code)

      # @return [Hash{Array => Error}] the first error of each path (a field's own error beats an
      #   undeclared key spelled like it, `:id` beside the field `id` under `keys: :string`)
      def to_h
        out = {}
        errors.each { |error| out[error.path] = error unless out.key?(error.path) }
        out
      end

      # @return [Array<String>] `"address.zip: String should match ..."`, one per error
      def messages = (@nodes.all?(Error) ? @nodes : Failure.flatten(@nodes, nil, [])).map(&:to_s)

      def ==(other) = other.instance_of?(Failure) && other.errors == errors
      alias eql? ==
      def hash = [Failure, errors].hash

      # @return [String]
      def inspect = "#<Adornment::Model::Failure #{messages.join('; ')}>"
      alias to_s inspect

      class << self
        # Appends every error of `nodes` to `out`, with `prefix` in front of its path.
        # @api private
        # @param failure [Failure, nil] what the errors read their {Error#input} from
        def flatten(nodes, prefix, out, failure = nil)
          nodes.each do |node|
            if !node.instance_of?(Error) then node.flatten_into(out, prefix, failure)
            elsif prefix then out << prefixed(node, prefix, failure)
            else out << (failure ? node.bound(failure) : node)
            end
          end
          out
        end

        # A nested error under `prefix`. A nested class's own `model_type` (its input was not a
        # Hash) takes the message of a nested value, where an instance of the class passes.
        # @api private
        def prefixed(error, prefix, failure)
          if error.code == :model_type && error.path.empty?
            Error.new([*prefix].freeze, :model_type, Messages.message(:model_type, error.ctx), error.ctx, failure)
          else
            Error.new([*prefix, *error.path].freeze, error.code, error.message, error.ctx, failure)
          end
        end

        # The nodes of a class's own `model_type` (its input is not a Hash), shared by its failures.
        # @api private
        # @param klass [Class]
        # @return [Array<Error>] frozen
        def root(klass)
          ctx = Messages.model(klass)
          [Error.new([].freeze, :model_type, Messages::ROOT_MODEL_TYPE, ctx)].freeze
        end
      end
    end

    # A nested DTO's failure under its field (`index` is the list item's, or nil): one node
    # per failing nested object, however many errors it holds. Paths are built when read. A plain
    # class: `Data.new` allocates 3 objects, this 1.
    # @api private
    class Nested
      attr_reader :prefix, :index, :inner

      # @param prefix [Array] the field's frozen path
      # @param index [Integer, nil]
      # @param inner [Failure, Error, Nested] (a Nested: an item of a list of lists)
      def initialize(prefix, index, inner)
        @prefix = prefix
        @index = index
        @inner = inner
        freeze
      end

      # Appends the inner errors to `out` with this node's prefix in front of their paths.
      # @param outer [Array, nil] the prefix of the enclosing node
      # @param failure [Failure, nil] see {Failure.flatten}
      def flatten_into(out, outer, failure)
        prefix = outer ? [*outer, *@prefix] : @prefix
        prefix = [*prefix, @index] unless nil.equal?(@index) # a map key may be a BasicObject, which has no `nil?`
        if @inner.instance_of?(Failure) then Failure.flatten(@inner.nodes, prefix, out, failure)
        elsif @inner.instance_of?(Nested) then @inner.flatten_into(out, prefix, failure)
        else out << Failure.prefixed(@inner, prefix, failure)
        end
      end
    end

    # An undeclared key under `extra: :forbid`; its Error is built when read.
    # @api private
    class ExtraKey
      attr_reader :key

      def initialize(key)
        @key = key
        freeze
      end

      def flatten_into(out, outer, failure)
        out << Error.new([*outer, @key].freeze, :extra_forbidden, EXTRA_MESSAGE, nil, failure)
      end
    end

    # The message of an undeclared key.
    EXTRA_MESSAGE = Messages.message(:extra_forbidden)
  end
end

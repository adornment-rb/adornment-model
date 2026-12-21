# frozen_string_literal: true

module Adornment
  module Model
    # A DTO declaration that cannot work: an unsupported type or option, a `Field` above
    # something that is not one `attr_reader`, a field added after compilation.
    class DefinitionError < StandardError; end

    # What a coercer returns when the value cannot be coerced.
    INVALID = Object.new
    def INVALID.inspect = "Adornment::Model::INVALID"
    INVALID.freeze

    # One failed check, Pydantic v2's error record: where (`path`, Pydantic's `loc`), what
    # (`code`, Pydantic's `type`: `:missing`, `:int_parsing`, `:greater_than`, ...; see
    # {Messages}), a message, the check's context (`ctx`: `{ ge: 1 }`, from the IR) and the value
    # it failed on (`input`, read on demand). A record, not an exception. Generated code appends
    # precompiled, frozen errors, so reporting a failing field allocates nothing.
    class Error
      # @return [Array<Symbol, Integer, Object>] frozen; `[]` is the input itself, `[:name]` a
      #   field, `[:address, :zip]` a nested field, `["key"]` an undeclared key as the input
      #   spelled it
      attr_reader :path
      # @return [Symbol]
      attr_reader :code
      # @return [String] frozen
      attr_reader :message
      # @return [Hash{Symbol => Object}, nil] frozen: the constraint's values (`{ ge: 1 }`,
      #   `{ pattern: "\\A\\d+\\z" }`, `{ expected: "'a' or 'b'" }`), or nil when the check has none
      attr_reader :ctx

      # @param path [Array] frozen by this constructor when it is not
      # @param code [Symbol]
      # @param message [String]
      # @param ctx [Hash, nil] frozen
      # @param failure [Failure, nil] the failure whose input {#input} reads (see {Failure#errors})
      def initialize(path, code, message, ctx = nil, failure = nil)
        @path = path.frozen? ? path : path.dup.freeze
        @code = code
        @message = message.frozen? ? message : message.dup.freeze
        @ctx = ctx
        @failure = failure
        freeze
      end

      # An error with its message from {Messages}.
      # @return [Error]
      def self.of(path, code, ctx = nil) = new(path, code, Messages.message(code, ctx), ctx)

      # The value the check failed on, as the input gave it (before any coercion), found by
      # walking {#path} into the input when asked (see {Failure#input_at}): the field's value; for
      # `missing`, the object the key is missing from (as Pydantic); for a map key's own error,
      # the key; for the input itself, the input. nil for an error read outside a {Failure}.
      # @return [Object]
      def input = @failure&.input_at(self)

      # @api private
      # @return [Error] this error, its {#input} read from `failure`
      def bound(failure) = Error.new(@path, @code, @message, @ctx, failure)

      # @return [Hash{Symbol => Object}] Pydantic's order: `{ type:, loc:, msg:, input:, ctx: }`
      #   (no `ctx` key when there is none)
      def to_h
        hash = { type: @code, loc: @path, msg: @message, input: input }
        hash[:ctx] = @ctx if @ctx
        hash
      end

      def ==(other) = other.instance_of?(Error) && other.path == @path && other.code == @code && other.message == @message && other.ctx == @ctx
      # {#==} with the fields compared by `eql?`, as {#hash} needs (a ctx `{ gt: 1 }` is `==`
      # to `{ gt: 1.0 }`, but not `eql?`).
      def eql?(other) = other.instance_of?(Error) && [other.path, other.code, other.message, other.ctx].eql?([@path, @code, @message, @ctx])
      def hash = [Error, @path, @code, @message, @ctx].hash

      # @return [String] `"address.zip: String should match pattern '\A\d{5}\z'"`
      def to_s = "#{@path.empty? ? '(input)' : @path.map { |element| Text.render(element) }.join('.')}: #{@message}"

      # @return [String]
      def inspect = "#<Adornment::Model::Error #{self} (#{@code})>"
    end

    # The type error of one value, chosen by what the value is (see {Messages.type_code}): a
    # lax Integer field reports `int_parsing` for text, `int_from_float` for 1.5, `int_type` for
    # anything else. One prebuilt node per type error the value can give; `for` allocates nothing.
    # @api private
    class TypeFailures
      # @param kind [Symbol]
      # @param coerced [Boolean] whether the value's coercer was tried
      # @param formats [Array<Symbol, String>, nil] a Time or Date field's formats (its parsing
      #   error names them)
      # @yieldparam code [Symbol]
      # @yieldparam ctx [Hash, nil] the error's context ({Messages.type_ctx})
      # @yieldreturn [Object] the node to record for `code` (an {Error}, or an engine's wrapper)
      def initialize(kind, coerced, formats = nil)
        @kind = kind
        @coerced = coerced
        @nodes = Messages.type_codes(kind, coerced).to_h { |code| [code, yield(code, Messages.type_ctx(kind, code, formats))] }.freeze
        freeze
      end

      # @param value [Object] the value as given
      # @return [Object] the node of its type error
      def for(value) = @nodes.fetch(Messages.type_code(@kind, @coerced, value))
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
      def flatten_into(out, outer)
        prefix = outer ? [*outer, *@prefix] : @prefix
        prefix = [*prefix, @index] unless @index.nil?
        if @inner.instance_of?(Failure) then Failure.flatten(@inner.nodes, prefix, out)
        elsif @inner.instance_of?(Nested) then @inner.flatten_into(out, prefix)
        else out << Failure.prefixed(@inner, prefix)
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

      def flatten_into(out, outer) = out << Error.new([*outer, @key].freeze, :extra_forbidden, EXTRA_MESSAGE)
    end

    # The message of an undeclared key.
    EXTRA_MESSAGE = Messages.message(:extra_forbidden)

    # What `validate` returns for invalid input. The list of errors is the primary API:
    # `errors` maps to FastAPI's `detail` and JSON:API's `errors`; `to_h` keys them by path.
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
      # @param keys [Symbol] the key style it was read in, `:string` or `:symbol`, or the casing
      #   ({Casing::RENAMING}) of its String keys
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
      def errors
        list = @nodes.all?(Error) ? @nodes : Failure.flatten(@nodes, nil, [])
        list.map { |error| error.bound(self) }.freeze
      end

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
        # @api private
        def flatten(nodes, prefix, out)
          nodes.each do |node|
            if node.instance_of?(Error) then out << (prefix ? prefixed(node, prefix) : node)
            else node.flatten_into(out, prefix)
            end
          end
          out
        end

        # A nested error under `prefix`. A nested class's own `model_type` (its input was not a
        # Hash) takes the message of a nested value, where an instance of the class passes.
        # @api private
        def prefixed(error, prefix)
          if error.code == :model_type && error.path.empty?
            Error.new([*prefix].freeze, :model_type, Messages.message(:model_type, error.ctx), error.ctx)
          else
            Error.new([*prefix, *error.path].freeze, error.code, error.message, error.ctx)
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

    # Raised by `validate!` and `new`.
    class ValidationError < StandardError
      # @return [Class] the DTO class
      attr_reader :dto
      # @return [Failure]
      attr_reader :failure

      # @param dto [Class]
      # @param failure [Failure]
      def initialize(dto, failure)
        @dto = dto
        @failure = failure
        super("#{Module.instance_method(:name).bind_call(dto) || 'DTO'} is invalid: #{failure.messages.join('; ')}")
      end

      # @return [Array<Error>]
      def errors = @failure.errors
    end

    # Reading an error's {Error#input}: its path walked into the input, guided by the class's IR,
    # so each step knows what it is in (a field of a class, a list, a map). No method of the input
    # runs: Hashes are read by walking their pairs with Hash's own `each_pair` (never a default
    # proc, never a subclass's `[]`, no key hashed again), Arrays with Array's own `[]`.
    # @api private
    module Locate
      EACH_PAIR = ::Hash.instance_method(:each_pair)
      ARRAY_AT = ::Array.instance_method(:[])
      private_constant :EACH_PAIR, :ARRAY_AT

      # A pair not found.
      ABSENT = Object.new.freeze

      class << self
        # @param root [Object] the input
        # @param model [Class, Hash, nil] the class that validated the input, or the type node a
        #   {TypeAdapter} validated it with
        # @param keys [Symbol] `:string`, `:symbol`, or a casing ({Casing::RENAMING}: String keys in it)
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
              return nil unless ::Hash === node

              if i == last && code == :extra_forbidden
                found = pair(node, element)
              else
                fields = Casing::RENAMING.include?(keys) ? Casing.ir(type[:class], keys)[:fields] : type[:class].schema[:fields]
                field = fields.find { |f| IR.step(f).equal?(element) } or return nil
                found = pair(node, keys == :symbol ? field[:name] : IR.key(field))
                return(i == last && code == :missing ? node : nil) if ABSENT.equal?(found)

                type = field[:type]
              end
            when :list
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

        # The value of `key` in `hash`, or {ABSENT}: the last pair whose key is `key` (equal Strings
        # compared as plain copies, anything else by identity), as {Input.plain} would read it.
        def pair(hash, key)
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
      # @param input [Hash]
      # @param known [Set] the declared keys, in the key style of the caller
      # @param errors [Array, nil]
      # @return [Array] `errors` (created when nil) with one {ExtraKey} per undeclared key
      # A key that is not a String or a Symbol is undeclared without being hashed again (its own
      # `hash` may raise); a String subclass key is looked up as a plain copy.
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

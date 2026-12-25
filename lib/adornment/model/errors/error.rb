# frozen_string_literal: true

module Adornment
  module Model
    # A DTO declaration that cannot work: an unsupported type or option, a `Field` above
    # something that is not one `attr_reader`, a field added after compilation.
    class DefinitionError < StandardError; end

    # One failed check: where (`path`, `loc` in {#to_h}), what
    # (`code`, `type` in {#to_h}: `:missing`, `:int_parsing`, `:greater_than`, ...; see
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
      # `missing`, the object the key is missing from; for a map key's own error,
      # the key; for the input itself, the input. nil for an error read outside a {Failure}.
      # @return [Object]
      def input = @failure&.input_at(self)

      # @api private
      # @return [Error] this error, its {#input} read from `failure`
      def bound(failure) = Error.new(@path, @code, @message, @ctx, failure)

      # @return [Hash{Symbol => Object}] in this order: `{ type:, loc:, msg:, input:, ctx: }`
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
        @only = @nodes.each_value.first if @nodes.size == 1
        @text = @nodes.fetch(Messages.type_code(kind, coerced, "")) # the same for every text, and most often asked
        freeze
      end

      # @param value [Object] the value as given
      # @return [Object] the node of its type error
      def for(value) = @only || (::String === value ? @text : @nodes.fetch(Messages.type_code(@kind, @coerced, value)))
    end

    # Raised by `validate!` and `new`.
    class ValidationError < StandardError
      # @return [Class, nil] the DTO class; nil when a {TypeAdapter} raised it
      attr_reader :dto
      # @return [Failure]
      attr_reader :failure

      # @param dto [Class, nil]
      # @param failure [Failure]
      def initialize(dto, failure)
        @dto = dto
        @failure = failure
        super("#{(dto && Module.instance_method(:name).bind_call(dto)) || 'DTO'} is invalid: #{failure.messages.join('; ')}")
      end

      # @return [Array<Error>]
      def errors = @failure.errors
    end
  end
end

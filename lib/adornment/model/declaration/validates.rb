# frozen_string_literal: true

module Adornment
  module Model
    # `Validates(:field, ...)` above `def self.check(value)`: a custom validator of those fields.
    #
    #   Validates(:name)
    #   def self.normalize_name(value) = value.strip.empty? ? Model.error("must not be blank") : value.strip
    #
    # It runs only for a present value that passed every built-in check (type, text, finiteness,
    # constraints, nested and list checks), the given `nil` of an optional field included; not
    # for defaults or missing keys. It receives the validated value (a String already frozen) and
    # returns the value to keep (possibly transformed; deep-frozen, not checked again) or
    # {Model.error}. One that raises gives a `validator_error` Failure ({Validators}).
    #
    # Several validators of one field run in order (ancestors' first, then declaration order);
    # the first error stops the chain. A subclass inherits them by field name, and replaces one by
    # redefining its method (`def self.normalize_name(value)` again, with or without
    # `Validates`): the generated code calls the method by name on the class. A `Validates` on the
    # redefinition replaces the field list.
    class Validates
      include Adornment::Annotation[targets: [:singleton]]

      # @return [Array<Symbol>] the field names (frozen by core)
      attr_reader :fields

      # @param fields [Array<Symbol>]
      # @raise [DefinitionError] for no names, or a name that is not a field name
      def initialize(*fields)
        raise DefinitionError, "Validates needs at least one field name: Validates(:name)" if fields.empty?

        fields.each do |field|
          next if ::Symbol === field && Attach::NAME.match?(field.name)

          raise DefinitionError, "Validates: field names are Symbols matching #{Attach::NAME.inspect}, got #{field.inspect}"
        end
        @fields = fields.uniq
      end

      # Core's attachment check: a singleton method of a Model class that is not compiled yet,
      # taking one argument.
      # @param site [Adornment::Core::Site]
      def validate(site)
        owner = site.owner
        raise DefinitionError, "Validates annotates a method of a Model class" unless Model.model?(owner)
        if owner.model_compiled?
          raise DefinitionError, "#{owner.name || owner.inspect} is already compiled; declare validators before the first use"
        end

        Validators.check_arity!(site.method, site.label)
      end
    end

    # What a validator returns for an invalid value: built with {Model.error}.
    class CustomError
      # @return [String]
      attr_reader :message
      # @return [Symbol]
      attr_reader :code
      # @return [Hash, nil] frozen (`validator_error`: the validator and the exception's class)
      attr_reader :ctx

      # @api private
      def initialize(message, code, ctx = nil)
        @message = message
        @code = code
        @ctx = ctx
        freeze
      end
    end

    # Running custom validators from generated code.
    # @api private
    module Validators
      SEND = ::BasicObject.instance_method(:__send__)
      KERNEL_CLASS = ::Kernel.instance_method(:class)
      MODULE_NAME = ::Module.instance_method(:name)
      private_constant :SEND, :KERNEL_CLASS, :MODULE_NAME

      class << self
        # Calls each validator method of `klass` on the value in turn.
        # @param klass [Class] the DTO class (validators are called on it, private ones too)
        # @param names [Array<Symbol>]
        # @param value [Object] a value that passed the built-in checks
        # @return [Object, CustomError] the value to keep (deep-frozen), or the error: the
        #   validator's own, or `validator_error` when one raised. Anything raised becomes that
        #   error, except what stops a process (signals, `exit`, out of memory), which propagates.
        def run(klass, names, value)
          name = nil
          names.each do |each|
            name = each
            value = SEND.bind_call(klass, name, value)
            return value if CustomError === value
          end
          Frozen.copy(value)
        rescue ::Exception => e # rubocop:disable Lint/RescueException
          raise if ::SignalException === e || ::SystemExit === e || ::NoMemoryError === e

          # The exception's class by Module#name (no method of the exception is called); its
          # message is not shown: it may hold anything.
          raised = MODULE_NAME.bind_call(KERNEL_CLASS.bind_call(e)) || "an exception"
          ctx = { validator: name || :conversion, error: raised }.freeze
          CustomError.new(Messages.message(:validator_error, ctx), :validator_error, ctx)
        end

        # @param path [Array] the field's frozen path
        # @param error [CustomError]
        # @return [Error]
        def at(path, error) = Error.new(path, error.code, error.message, error.ctx)

        # @param method [UnboundMethod, Method]
        # @param label [String] for the message
        # @raise [DefinitionError] unless the method can be called with exactly one argument
        def check_arity!(method, label)
          required = method.parameters.count { |kind, _| kind == :req }
          positional = method.parameters.count { |kind, _| %i[req opt].include?(kind) }
          rest = method.parameters.any? { |kind, _| kind == :rest }
          keywords = method.parameters.any? { |kind, _| kind == :keyreq }
          return if required <= 1 && (positional >= 1 || rest) && !keywords

          raise DefinitionError, "#{label}: a validator takes the value as its one argument (def self.x(value))"
        end
      end
    end

    class << self
      # What a custom validator returns for an invalid value.
      # @param message [String]
      # @param code [Symbol] the Error's code (`:custom` unless given)
      # @return [CustomError]
      # @raise [ArgumentError] for a message that is not a String or a code that is not a Symbol
      def error(message, code: :custom)
        raise ArgumentError, "Model.error: the message is a String, got #{message.class}" unless ::String === message
        raise ArgumentError, "Model.error: code: is a Symbol, got #{code.class}" unless ::Symbol === code

        CustomError.new(message.frozen? ? message : ::String.new(message).freeze, code)
      end
    end
  end
end

# frozen_string_literal: true

module Adornment
  module Model
    # A DTO class's configuration, resolved before compilation and baked into the generated code.
    #
    # @!attribute [r] mode
    #   @return [Symbol] `:lax` (coerce with {Coerce::LAX}) or `:strict` (exact types)
    # @!attribute [r] extra
    #   @return [Symbol] `:ignore` (undeclared keys are dropped) or `:forbid` (they are issues)
    # @!attribute [r] keys
    #   @return [Symbol] `:string` or `:symbol`: the keys `validate` reads
    # @!attribute [r] max_depth
    #   @return [Integer] how many times a class that is part of a recursive cycle may nest inside
    #     itself in one input (1..256); deeper input is a `depth_exceeded` error. Validation
    #     recurses in Ruby, so the cap leaves room in the smallest default stack, a Fiber's
    #     (Ruby 4.0.5: 300 levels pass in a Fiber, 500 overflow). Classes outside any cycle
    #     ignore it (their code has no depth check).
    # @!attribute [r] pattern_timeout
    #   @return [Integer, Float, nil] seconds: the `timeout:` given to each `pattern:` Regexp
    #     that can backtrack (not `Regexp.linear_time?`) and has no timeout of its own. nil (the
    #     default): none is given, and such a pattern warns when its class compiles unless
    #     `Regexp.timeout` is set by then.
    # @!attribute [r] engine
    #   @return [Symbol, nil] the engine that compiles the class (a key of {Engine::ENGINES});
    #     nil: {Model.default_engine}, read at compilation (see {Engine.resolve})
    # @!attribute [r] frozen
    #   @return [Boolean] whether instances are frozen once built (true, the default). false keeps
    #     the instance itself unfrozen (an exception class that must take its backtrace and cause
    #     when raised); its field values are frozen either way.
    Config = Data.define(:mode, :extra, :keys, :max_depth, :pattern_timeout, :engine, :frozen) do
      # The accepted values of each key: a list of choices, a Range of Integers, `:seconds`
      # (nil, or a positive finite Integer or Float), or `:engine` (nil, or an engine name).
      const_set(:CHOICES, { mode: %i[lax strict].freeze, extra: %i[ignore forbid].freeze,
                            keys: %i[string symbol].freeze, max_depth: (1..256), pattern_timeout: :seconds,
                            engine: :engine, frozen: [true, false].freeze }.freeze)

      # @param overrides [Hash]
      # @return [Hash] `overrides`, checked and frozen
      # @raise [ArgumentError]
      def self.check(overrides)
        overrides.each do |key, value|
          choices = self::CHOICES[key]
          raise ArgumentError, "unknown Model configuration #{key}: (known: #{[*self::CHOICES.keys, :description].map { |k| "#{k}:" }.join(', ')})" unless choices

          if choices == :seconds
            next if value.nil? || ((value.instance_of?(Integer) || value.instance_of?(Float)) && value.finite? && value.positive?)

            raise ArgumentError, "#{key}: must be nil or a positive number of seconds, got #{value.inspect}"
          end
          if choices == :engine
            next if value.nil? || Engine::ENGINES.key?(value)

            raise ArgumentError, "#{key}: must be nil or one of #{Engine::ENGINES.keys.map(&:inspect).join(', ')}, got #{value.inspect}"
          end
          if choices.is_a?(Range)
            next if value.instance_of?(Integer) && choices.cover?(value)

            raise ArgumentError, "#{key}: must be an Integer in #{choices}, got #{value.inspect}"
          end
          raise ArgumentError, "#{key}: must be one of #{choices.map(&:inspect).join(', ')}, got #{value.inspect}" unless choices.include?(value)
        end
        overrides.dup.freeze
      end
    end

    # The configuration of a class that sets nothing.
    DEFAULT_CONFIG = Config.new(mode: :lax, extra: :ignore, keys: :string, max_depth: 64, pattern_timeout: nil, engine: nil, frozen: true)

    # The module `Adornment::Model[...]` returns. Including it makes the includer a DTO class (once)
    # and applies its configuration overrides.
    class Configuration < Module
      # @return [Hash] the given configuration keys (frozen)
      attr_reader :overrides
      # @return [String, nil] what the class is, for its JSON Schema. Not configuration: it does not say how the
      #   class validates, and a subclass does not inherit it
      attr_reader :description

      # @param given [Hash] configuration keys, and `description:`
      # @raise [ArgumentError] for unknown keys or values
      def initialize(given)
        super()
        @overrides = Config.check(given.except(:description))
        if given.key?(:description)
          problem = Schema::Documentation.problem(:description, given[:description])
          raise ArgumentError, problem if problem

          @description = Frozen.copy(given[:description])
        end
        freeze
      end

      # @return [String] e.g. `Adornment::Model[mode: :strict]`
      def inspect
        given = @description ? @overrides.merge(description: @description) : @overrides
        "Adornment::Model[#{given.map { |k, v| "#{k}: #{v.inspect}" }.join(', ')}]"
      end
      alias to_s inspect

      private

      def included(base)
        super
        raise ArgumentError, "#{inspect} can only be included in a class, not #{base.inspect}" unless base.is_a?(Class)
        raise DefinitionError, "#{base.inspect} is already compiled; configure it before its first use" if base.respond_to?(:model_compiled?) && base.model_compiled?

        unless base < InstanceMethods
          base.include(InstanceMethods)
          base.extend(ClassMethods)
          base.extend(Compilation::Stubs)
          base.include(DECLARING)
          Compilation.register(base)
        end
        # Only this class's own keys: the parent's configuration is merged under them when read.
        base.instance_variable_set(:@__model_overrides, base.model_overrides.merge(@overrides).freeze)
        base.instance_variable_set(:@__model_description, @description) if @description
      end

      def extend_object(_base) = raise(ArgumentError, "use include #{inspect}, not extend")
      def prepend_features(_base) = raise(ArgumentError, "use include #{inspect}, not prepend")
    end
  end
end

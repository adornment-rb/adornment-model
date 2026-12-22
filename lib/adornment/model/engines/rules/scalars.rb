# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Rules
        # A value without parts: its exact type (or the mode's coercion into it), then its constraints.
        class ScalarRule < Rule
          def initialize(node, path, context, coercer)
            super
            node[:constraints].each { |option, bound| instance_variable_set(:"@#{option}", bound) }
          end

          def apply(value, _depth)
            return if @nullable && nil.equal?(value)

            unless exact?(value)
              given = value
              value = @coercer ? @coercer.coerce(given) : INVALID
              return @type_errors.for(given) if INVALID.equal?(value)
            end
            broken(value) || stored(value)
          end

          # For {FastCheck}.
          def one_of?(value) = @in.include?(value)

          private

          # @return [Rejected, nil] the error of the first constraint the value breaks
          def broken(value) = (@errors[:in] if @in && !@in.include?(value))
          def stored(value) = value
        end

        class SymbolRule < ScalarRule
          def exact?(value) = ::Symbol === value
        end

        class BooleanRule < ScalarRule
          def exact?(value) = true.equal?(value) || false.equal?(value)
        end

        # Its `coercer` is the {AnyOf::Reader} of its members.
        class AnyOfRule < ScalarRule
          def exact?(_value) = false
        end

        # Numbers, Times and Dates.
        class ComparableRule < ScalarRule
          private

          def broken(value)
            if @gt && !(value > @gt) then @errors[:gt]
            elsif @ge && !(value >= @ge) then @errors[:ge]
            elsif @lt && !(value < @lt) then @errors[:lt]
            elsif @le && !(value <= @le) then @errors[:le]
            elsif @in && !@in.include?(value) then @errors[:in]
            end
          end
        end

        class IntegerRule < ComparableRule
          def exact?(value) = ::Integer === value
        end

        class FloatRule < ComparableRule
          def initialize(node, path, context, coercer)
            super
            @not_finite = context.rejected(path, :finite_number)
          end

          def exact?(value) = ::Float === value

          private

          # After the coercion: `Float("1e400")` is Infinity.
          def broken(value) = value.finite? ? super : @not_finite
        end

        class TimeRule < ComparableRule
          def initialize(node, path, context, coercer)
            super
            @copy = !context.dump?
          end

          def exact?(value) = Temporal.time?(value)

          private

          def stored(value) = @copy && !value.frozen? ? value.dup.freeze : value
        end

        class DateRule < TimeRule
          def exact?(value) = Temporal.date?(value)
        end

        class StringRule < ScalarRule
          def initialize(node, path, context, coercer)
            super
            @copy = !context.dump?
            @not_unicode = context.rejected(path, :string_unicode)
            return unless @pattern

            @not_matched = @errors[:pattern]
            @timed_out = context.rejected(path, :pattern_timeout, Messages.timeout(@pattern))
          end

          def exact?(value) = ::String === value && value.instance_of?(::String)

          # @return [Rejected, nil] the error of a text that does not match the pattern
          def mismatch(value)
            @not_matched unless @pattern.match?(value)
          rescue ::Regexp::TimeoutError
            @timed_out
          end

          private

          def broken(value)
            # Before any length, pattern or `in:` sees the text.
            if !(value.ascii_only? || Text.valid?(value)) then @not_unicode
            elsif @min_length && value.length < @min_length then @errors[:min_length]
            elsif @max_length && value.length > @max_length then @errors[:max_length]
            else (mismatch(value) if @pattern) || (@errors[:in] if @in && !@in.include?(value))
            end
          end

          def stored(value) = @copy && !value.frozen? ? value.dup.freeze : value
        end

        # An `Any`: no checks; its deeply frozen copy, which fails only for a value nested too deep.
        class AnyRule < Rule
          def initialize(node, path, context, coercer)
            super
            @max_depth = context.config[:max_depth]
            @too_deep = context.rejected(path, :depth_exceeded, { max_depth: @max_depth }.freeze)
          end

          # Its nil is a value like any other.
          def nullable? = false

          def apply(value, _depth)
            copy = Frozen.copy(value, @max_depth)
            Frozen::TOO_DEEP.equal?(copy) ? @too_deep : copy
          end
        end
      end
    end
  end
end

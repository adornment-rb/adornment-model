# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Rules
        # A value without parts. Every scalar rule's `apply` takes the same four steps:
        #
        # 1. A value of exactly the type goes on to step 3. A nil is stored where nil is allowed.
        # 2. Any other value is converted by the mode (lax: `"42"` for an Integer; JSON: text for a Time), or
        #    refused with the type error of what was given.
        # 3. The first constraint it breaks refuses it.
        # 4. It is stored: as it is, or as a frozen copy when it is the caller's String, Time or Date.
        #
        # Each class writes the steps out. Shared through one method, every value that is not right at once
        # would pay two more calls, as much as the steps themselves take.
        class ScalarRule < Rule
          def initialize(node, path, context, coercer)
            super
            @type_error = @type_errors.for(nil) unless coercer # the only one, when nothing converts
            @in = node[:constraints][:in]
            @not_listed = @errors[:in]
          end

          # For {FastCheck}.
          def one_of?(value) = @in.include?(value)
        end

        class SymbolRule < ScalarRule
          def apply(value, _depth)
            unless ::Symbol === value
              return if nil.equal?(value) && @nullable
              return @type_error unless @coercer

              given = value
              value = @coercer.coerce(given)
              return @type_errors.for(given) if INVALID.equal?(value)
            end
            @in && !@in.include?(value) ? @not_listed : value
          end
        end

        class BooleanRule < ScalarRule
          def apply(value, _depth)
            unless true.equal?(value) || false.equal?(value)
              return if nil.equal?(value) && @nullable
              return @type_error unless @coercer

              given = value
              value = @coercer.coerce(given)
              return @type_errors.for(given) if INVALID.equal?(value)
            end
            @in && !@in.include?(value) ? @not_listed : value
          end
        end

        # No value is an `AnyOf` at once: its coercer, the {AnyOf::Reader} of its members, reads every one.
        class AnyOfRule < ScalarRule
          def apply(value, _depth)
            return if nil.equal?(value) && @nullable

            read = @coercer.coerce(value)
            return @type_errors.for(value) if INVALID.equal?(read)

            @in && !@in.include?(read) ? @not_listed : read
          end
        end

        # Numbers, Times and Dates: what `gt:`, `ge:`, `lt:`, `le:` and `in:` compare.
        class ComparableRule < ScalarRule
          def initialize(node, path, context, coercer)
            super
            @gt, @ge, @lt, @le = node[:constraints].values_at(:gt, :ge, :lt, :le)
            @not_gt, @not_ge, @not_lt, @not_le = @errors.values_at(:gt, :ge, :lt, :le)
            @bounded = !node[:constraints].empty?
          end

          private

          # @return [Rejected, nil] the error of the first bound the value breaks
          def out_of_bounds(value)
            if @gt && !(value > @gt) then @not_gt
            elsif @ge && !(value >= @ge) then @not_ge
            elsif @lt && !(value < @lt) then @not_lt
            elsif @le && !(value <= @le) then @not_le
            elsif @in && !@in.include?(value) then @not_listed
            end
          end
        end

        class IntegerRule < ComparableRule
          def apply(value, _depth)
            unless ::Integer === value
              return if nil.equal?(value) && @nullable
              return @type_error unless @coercer

              given = value
              value = @coercer.coerce(given)
              return @type_errors.for(given) if INVALID.equal?(value)
            end
            @bounded ? out_of_bounds(value) || value : value
          end
        end

        class FloatRule < ComparableRule
          def initialize(node, path, context, coercer)
            super
            @not_finite = context.rejected(path, :finite_number)
          end

          def apply(value, _depth)
            unless ::Float === value
              return if nil.equal?(value) && @nullable
              return @type_error unless @coercer

              given = value
              value = @coercer.coerce(given)
              return @type_errors.for(given) if INVALID.equal?(value)
            end
            # After the coercion: `Float("1e400")` is Infinity.
            return @not_finite unless value.finite?

            @bounded ? out_of_bounds(value) || value : value
          end
        end

        class TimeRule < ComparableRule
          def initialize(node, path, context, coercer)
            super
            @copy = !context.dump? # a written Hash gets its text, not the Time
          end

          def apply(value, _depth)
            unless Temporal.time?(value)
              return if nil.equal?(value) && @nullable
              return @type_error unless @coercer

              given = value
              value = @coercer.coerce(given)
              return @type_errors.for(given) if INVALID.equal?(value)
            end
            refused = out_of_bounds(value) if @bounded
            refused || (@copy && !value.frozen? ? value.dup.freeze : value)
          end
        end

        class DateRule < ComparableRule
          def initialize(node, path, context, coercer)
            super
            @copy = !context.dump?
          end

          def apply(value, _depth)
            unless Temporal.date?(value)
              return if nil.equal?(value) && @nullable
              return @type_error unless @coercer

              given = value
              value = @coercer.coerce(given)
              return @type_errors.for(given) if INVALID.equal?(value)
            end
            refused = out_of_bounds(value) if @bounded
            refused || (@copy && !value.frozen? ? value.dup.freeze : value)
          end
        end

        class StringRule < ScalarRule
          def initialize(node, path, context, coercer)
            super
            @copy = !context.dump? # a written Hash may hold the caller's text
            @min_length, @max_length, @pattern = node[:constraints].values_at(:min_length, :max_length, :pattern)
            @not_unicode = context.rejected(path, :string_unicode)
            @too_short, @too_long, @not_matched = @errors.values_at(:min_length, :max_length, :pattern)
            @timed_out = context.rejected(path, :pattern_timeout, Messages.timeout(@pattern)) if @pattern
          end

          def apply(value, _depth)
            unless (text = ::String) === value && value.instance_of?(text)
              return if nil.equal?(value) && @nullable
              return @type_error unless @coercer

              given = value
              value = @coercer.coerce(given)
              return @type_errors.for(given) if INVALID.equal?(value)
            end
            # Before any length, pattern or `in:` sees the text.
            return @not_unicode unless value.ascii_only? || Text.valid?(value)
            return @too_short if @min_length && value.length < @min_length
            return @too_long if @max_length && value.length > @max_length

            refused = mismatch(value) if @pattern
            return refused if refused
            return @not_listed if @in && !@in.include?(value)

            @copy && !value.frozen? ? value.dup.freeze : value
          end

          # For `apply`, and for the pattern branch of a generated method ({Compiler#pattern}).
          # @return [Rejected, nil] the error of a text that does not match the pattern, or that takes it too long
          def mismatch(value)
            @not_matched unless @pattern.match?(value)
          rescue ::Regexp::TimeoutError
            @timed_out
          end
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

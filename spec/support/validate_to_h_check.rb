# frozen_string_literal: true

# Used by spec/conformance/validate_to_h_spec.rb and spec/fuzz/validate_to_h_differential_spec.rb.
#
# `validate_to_h` against `validate` + `to_h`, on the conformance suite's own inputs: the whole
# suite runs again on each engine, and every time a class's `__model_validate_str` or
# `__model_validate_sym` returns (the top-level call and every nested one; `validate`, `validate!`
# and `new` all go through them) its input, depth and result are recorded. In an `after` hook
# (the example's own assertions done, its stubbed constants still there), each input goes through
# `__model_validate_to_h_*` at the same depth (the engine's own, and the count of `AnyOf` readers around
# the call, which a class that reaches itself through an `AnyOf` is bounded by): valid input must give the instance's `__model_dump`,
# compared strictly ({ValidateToHCheck.difference}); invalid input the same Failure (errors with
# their paths, codes, messages, ctx and inputs, and the input as given). Not compared: a call that
# raised, and a call where a default factory ran (a factory may count its calls; spec/validate_to_h_spec.rb
# covers factories). An example that changed its input after validating it would show here as a
# disagreement (none does).
module ValidateToHCheck
  CLASS_OF = Kernel.instance_method(:class)
  EACH_PAIR = Hash.instance_method(:each_pair)
  IDENTITY = Hash.instance_method(:compare_by_identity?)
  SET_EACH = Set.instance_method(:each)
  # Leaves compared with their own `==` (core value classes, read before any other method).
  VALUES = [Integer, Symbol, NilClass, TrueClass, FalseClass, Rational, Complex, Date].freeze
  METHODS = { __model_validate_str: :__model_validate_to_h_str, __model_validate_sym: :__model_validate_to_h_sym }.freeze
  # {Adornment::Model::AnyOf::Reader}'s Fiber-local count, and the results it keeps while the count is not 0.
  ANY_OF_DEPTH = :__adornment_model_any_of_depth
  ANY_OF_MADE = :__adornment_model_any_of_made

  @counts = Hash.new(0)

  class << self
    attr_reader :counts

    # Records every validate return until {.check_all}.
    def record
      @calls = calls = []
      @trace = TracePoint.new(:return) do |tp|
        next unless METHODS.key?(tp.method_id)

        result = tp.return_value
        next unless result.instance_of?(tp.self) || result.instance_of?(Adornment::Model::Failure)

        scope = tp.binding
        given = scope.local_variable_defined?(:given) && scope.local_variable_get(:given)
        depth = scope.local_variable_get(:depth) if scope.local_variable_defined?(:depth)
        calls << [tp.self, METHODS.fetch(tp.method_id), given || scope.local_variable_get(:input), depth, result, Thread.current[ANY_OF_DEPTH]]
      end
      @trace.enable
    end

    # Compares every recorded call; raises the first disagreement.
    def check_all
      @trace.disable
      @calls.each do |call|
        mismatch = check(*call)
        raise mismatch if mismatch
      end
    end

    # @return [String, nil] what differs between validate's result (as to_h dumps it) and
    #   validate_to_h's, or nil
    def compare(klass, result, actual)
      valid = result.instance_of?(klass)
      valid ? difference(klass.__model_dump(result), actual) : failure_difference(result, actual)
    end

    private

    def check(klass, name, input, depth, result, readers)
      if factory_ran?(klass, input)
        @counts[:factory] += 1
        return
      end

      valid = result.instance_of?(klass)
      dump = klass.method(name)
      outside = Thread.current[ANY_OF_DEPTH]
      Thread.current[ANY_OF_DEPTH] = readers
      # The depth, when the dump method takes it (a recursive class's; plain's methods always do).
      actual = begin
        dump.arity == 1 ? dump.call(input) : dump.call(input, depth)
      ensure
        Thread.current[ANY_OF_DEPTH] = outside
        Thread.current[ANY_OF_MADE] = nil
      end
      @counts[valid ? :valid : :invalid] += 1
      problem = compare(klass, result, actual)
      return unless problem

      "#{klass.inspect}.#{name}: #{problem}\nvalidate: #{result.inspect}\nvalidate_to_h: #{actual.inspect}"
    rescue StandardError, SystemStackError => e
      "#{klass.inspect}.#{name} raised #{e.class}: #{e.message}\n#{e.backtrace.first(5).join("\n")}"
    end

    def factory_ran?(klass, input)
      return false unless Hash === input

      klass.schema[:fields].any? do |field|
        field.key?(:default_factory) && !input.key?(name = field[:name]) && !input.key?(name.name)
      end
    end

    def failure_difference(expected, actual)
      return "not a Failure" unless actual.instance_of?(Adornment::Model::Failure)
      return "different errors" unless expected == actual
      return "different input" unless expected.input.equal?(actual.input)

      expected.errors.zip(actual.errors).each do |e, a|
        problem = difference(e.input, a.input)
        return "#{e.path.inspect}: different error input (#{problem})" if problem
      end
      nil
    end

    # nil when `a` and `b` are the same data, else what differs: the same class; Hashes with the
    # same pairs in the same order (and identity comparison), Arrays and Sets with the same
    # elements in order, Strings with the same bytes and encoding, Floats equal or both NaN, core
    # values `==`, anything else the same object. A cycle must close at the same place on both
    # sides. Reads no method of the values beyond those.
    def difference(a, b, at = [], seen = {}.compare_by_identity)
      return if a.equal?(b)

      klass = CLASS_OF.bind_call(a)
      return "#{at.inspect}: #{klass} vs #{CLASS_OF.bind_call(b)}" unless klass == CLASS_OF.bind_call(b)

      if klass == Hash || klass == Array || klass == Set
        return (seen[a].equal?(b) ? nil : "#{at.inspect}: a cycle closes elsewhere") if seen.key?(a)

        seen[a] = b
        return "#{at.inspect}: identity comparison differs" if klass == Hash && IDENTITY.bind_call(a) != IDENTITY.bind_call(b)

        x = elements(a)
        y = elements(b)
        return "#{at.inspect}: sizes #{x.size} vs #{y.size}" unless x.size == y.size

        x.each_index do |i|
          if klass == Hash
            problem = difference(x[i][0], y[i][0], [*at, :"key #{i}"], seen) || difference(x[i][1], y[i][1], [*at, x[i][0]], seen)
          else
            problem = difference(x[i], y[i], [*at, i], seen)
          end
          return problem if problem
        end
        nil
      elsif klass == Float then "#{at.inspect}: #{a} vs #{b}" unless a == b || (a.nan? && b.nan?)
      elsif klass == String then "#{at.inspect}: #{a.inspect} vs #{b.inspect}" unless a == b && a.encoding == b.encoding
      elsif VALUES.include?(klass) then "#{at.inspect}: #{a.inspect} vs #{b.inspect}" unless a == b
      # A Time: the same instant in the same zone (`==` alone ignores the offset).
      elsif klass == Time then "#{at.inspect}: #{a.inspect} vs #{b.inspect}" unless a == b && a.utc_offset == b.utc_offset && a.utc? == b.utc?
      else "#{at.inspect}: different #{klass} objects"
      end
    end

    def elements(value)
      return [*value] if Array === value

      out = []
      Hash === value ? EACH_PAIR.bind_call(value) { |k, v| out << [k, v] } : SET_EACH.bind_call(value) { |e| out << e }
      out
    end
  end
end


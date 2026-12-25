# frozen_string_literal: true

module Adornment
  module Model
    # The model's one immutability rule, for `Any` values, default factories' results, custom
    # validators' results and the IR: a deeply frozen copy, made without calling a method of the
    # value (Ruby input may be hostile; `validate` never raises).
    #
    # - A mutable String, Array, Hash or Set, subclasses included, becomes its plain base class,
    #   frozen, its contents copied the same way. A Hash loses its `default` and `default_proc`
    #   and keeps identity comparison; its keys are kept as they are (never hashed again: an
    #   ordinary Hash already holds String keys as frozen copies).
    # - A value that is already deeply frozen (`Ractor.shareable?`) is kept as it is, class
    #   included. Its depth is counted first.
    # - Anything else (numbers, Symbols, nil, Procs, IO, model instances, any other object) is
    #   kept by reference, not frozen: freezing it would change the caller's object.
    # - Cycles and shared parts are copied once.
    # - A Set whose elements cannot be hashed again (an element's own `hash` or `eql?` raises) is
    #   kept as given: a Set cannot be copied without hashing its elements.
    module Frozen
      # What {.copy} returns for a value nested deeper than its `max_depth`.
      TOO_DEEP = Object.new
      def TOO_DEEP.inspect = "Adornment::Model::Frozen::TOO_DEEP"
      TOO_DEEP.freeze

      IDENTITY = ::Hash.instance_method(:compare_by_identity?)
      EACH_PAIR = ::Hash.instance_method(:each_pair)
      FLATTEN = ::Hash.instance_method(:flatten)
      SET_EACH = ::Set.instance_method(:each)
      SET_TO_A = ::Set.instance_method(:to_a)
      FROZEN = ::Kernel.instance_method(:frozen?)
      private_constant :IDENTITY, :EACH_PAIR, :FLATTEN, :SET_EACH, :SET_TO_A, :FROZEN

      class << self
        # @param value [Object]
        # @param max_depth [Integer, nil] how many levels of containers a value may have (nil: no
        #   limit, for trusted values)
        # @return [Object] the frozen copy, `value` itself (see {Frozen}), or {TOO_DEEP}
        def copy(value, max_depth = nil) = element(value, max_depth, 0, nil)

        private

        # @param depth [Integer] the levels of containers around `value`
        # @param seen [Hash{Object => Object}, nil] originals to their copies (identity), made when
        #   the first container is copied
        def element(value, max_depth, depth, seen)
          if ::String === value
            # One allocation, a plain String with the same bytes and encoding; no method of `value`
            # runs (`frozen?` through `bind_call` would allocate twice).
            ::Ractor.shareable?(value) ? value : "#{value}".freeze
          elsif Temporal.value?(value)
            # Exactly a Time or a Date: a frozen copy (Time#localtime changes a Time in place).
            Temporal.frozen(value)
          elsif ::Array === value || ::Hash === value || ::Set === value
            # The container's own checks are here, not in a method of their own: every level of a nested
            # value costs the stack one frame less, and a Fiber's stack is small.
            return seen[value] if seen&.key?(value)

            # (The value's own `frozen?` only where no class can have its own; `bind_call` allocates.)
            if value.instance_of?(::Array) || value.instance_of?(::Hash) ? value.frozen? : FROZEN.bind_call(value)
              return TOO_DEEP if max_depth && deeper?(value, max_depth - depth, nil)
              if ::Ractor.shareable?(value)
                seen[value] = value if seen
                return value
              end
            end

            seen ||= {}.compare_by_identity
            depth += 1
            return TOO_DEEP if max_depth && depth > max_depth

            if ::Array === value then array_copy(value, max_depth, depth, seen)
            elsif ::Hash === value then hash_copy(value, max_depth, depth, seen)
            else set_copy(value, max_depth, depth, seen)
            end
          else
            value
          end
        end

        # Whether a frozen container has more than `levels` levels of containers, itself included. Asked before
        # `Ractor.shareable?`: that walks a frozen value to its end in C, and overflows the stack on a deep one.
        # The parts are taken in the order it takes them, a Hash's keys too, and each once.
        # @param counted [Hash{Object => true}, nil] the containers met so far (identity)
        def deeper?(value, levels, counted)
          return true if levels.zero?

          parts = if ::Array === value then value.instance_of?(::Array) ? value : ::Array.new(value)
                  elsif ::Hash === value then FLATTEN.bind_call(value)
                  elsif ::Set === value then SET_TO_A.bind_call(value)
                  else return false
                  end
          container = ::Enumerable # which the three are, and no text or number
          i = 0
          size = parts.size
          while i < size
            part = parts[i]
            if container === part && !(counted ||= {}.compare_by_identity).key?(part)
              counted[part] = true
              return true if deeper?(part, levels - 1, counted)
            end
            i += 1
          end
          false
        end

        # Copied in C (`Array.new`), then each element replaced in the copy.
        def array_copy(value, max_depth, depth, seen)
          seen[value] = out = ::Array.new(value)
          i = 0
          while i < out.size
            item = element(out[i], max_depth, depth, seen)
            return TOO_DEEP if TOO_DEEP.equal?(item)

            out[i] = item
            i += 1
          end
          out.freeze
        end

        # Copied in C (`Hash[]`: the keys are not hashed again), then each value replaced in the
        # copy. An identity Hash is rebuilt (identity keys hash in C).
        def hash_copy(value, max_depth, depth, seen)
          if IDENTITY.bind_call(value)
            out = {}.compare_by_identity
            EACH_PAIR.bind_call(value) { |k, v| out[k] = v }
          else
            out = ::Hash[value]
          end
          seen[value] = out
          too_deep = false
          out.transform_values! do |v|
            next v if too_deep

            copied = element(v, max_depth, depth, seen)
            too_deep = true if TOO_DEEP.equal?(copied)
            copied
          end
          too_deep ? TOO_DEEP : out.freeze
        end

        def set_copy(value, max_depth, depth, seen)
          seen[value] = out = ::Set.new
          too_deep = false
          SET_EACH.bind_call(value) do |v|
            next if too_deep

            copied = element(v, max_depth, depth, seen)
            too_deep = true if TOO_DEEP.equal?(copied)
            out << copied
          end
          too_deep ? TOO_DEEP : out.freeze
        rescue ::StandardError
          # An element's own `hash` or `eql?` raised: the Set is kept as given.
          seen[value] = value
        end
      end
    end
  end
end

# frozen_string_literal: true

module Adornment
  module Model
    # The type itself is in types/any_of.rb.
    module AnyOf
      # Reads a value as the first member type that accepts it ({Coerce.for} gives it to the engines).
      #
      # The members are read in strict mode, in order: a value that is one of the types stays what it is. Then,
      # but for a strict class's input that is not JSON, come the members JSON writes as something else (a Date
      # is text, 1.0 may be `1`), read as strict mode reads JSON. A member with a model class in it is tried once,
      # with both readings in one: tried twice at every level, a class nested in itself would take a time that
      # doubles with each level.
      #
      # A class may reach itself through a member (`Field AnyOf[Integer, Expr]` in `Expr`, or a list of it).
      # Each member is validated on its own, from depth 0, so the engines' count of nested classes never
      # sees such a cycle: the reader counts it. How many of these readers are inside one another is kept
      # per Fiber (a stack is a Fiber's), and a value nested deeper than the smallest `max_depth:` of the
      # recursive classes among the members is refused like any value no member accepts. Readers whose
      # members cannot come back to a class cost nothing more.
      #
      # With such a class in more than one member (`AnyOf[And, Or]` in a field of both), each of them reads what
      # is inside the same value, which would double the time at every level. So a reader inside others keeps
      # what it made of a Hash or an Array until the outermost one is done, and a value is read once by each.
      class Reader
        # `[written, json]` => an `AnyOf`'s node => its reader, so that every method generated for a class shares
        # one. Held weakly: the generated methods keep the reader, and one that nothing keeps is built again.
        BUILT = [true, false].product([true, false]).to_h { |variant| [variant, ObjectSpace::WeakMap.new] }.freeze
        # The Fiber-local count of readers inside one another.
        DEPTH = :__adornment_model_any_of_depth
        # What they made of the values so far, also the Fiber's: depth => reader => value => result, by identity.
        # By depth, because `max_depth:` may refuse a value in one place and not in another.
        MADE = :__adornment_model_any_of_made
        private_constant :BUILT, :DEPTH, :MADE

        class << self
          # @param node [Hash] an `AnyOf`'s IR node
          # @param written [Boolean] whether to read what JSON writes for the types too
          # @param json [Boolean] whether the value comes from JSON.parse: a model class is read by its JSON method
          # @param casing [Symbol] one of {Casing::STYLES}: how its model classes are read
          # @return [Reader]
          def of(node, written:, json:, casing: :declared)
            # Where it makes no difference, one reader does.
            written &&= node[:members].any? { |member| written?(member) }
            json &&= node[:members].any? { |member| classes?(member) }
            return new(node, written, json, casing) unless casing == :declared

            BUILT.fetch([written, json])[node] ||= new(node, written, json, casing)
          end

          # Whether JSON writes a value of the type, or one inside it, as something else.
          def written?(member)
            IR.nodes(member, members: true).any? do |node|
              kind = node[:kind]
              Coerce::STRICT_JSON.key?(kind) || Temporal::KINDS.include?(kind) || (kind == :map && node[:key][:kind] == :integer)
            end
          end

          def classes?(member) = !IR.classes(member, members: true).empty?
        end

        def initialize(node, written, json, casing)
          again = []
          @members = node[:members].map do |member|
            mode = written && Reader.written?(member) ? :strict_json : :strict
            next Engine.value_validator(member, mode: mode, casing: casing, json: json) if Reader.classes?(member)

            again << Engine.value_validator(member, mode: mode, casing: casing) unless mode == :strict
            Engine.value_validator(member, mode: :strict, casing: casing)
          end.concat(again)
          classes = node[:members].map { |member| IR.classes(member, members: true) }
          recursive = classes.map { |each| each.select { |klass| IR.recursive?(klass, members: true) } }
          @max_depth = recursive.flatten.map { |klass| klass.model_config.max_depth }.min
          @repeats = recursive.count(&:any?) > 1
          # One object may be given in two places. Its instance is in both only when nothing can change it; else it is
          # made again, by the member that took the value.
          @frozen = classes.flatten.uniq.flat_map { |klass| [klass, *IR.reached(klass, members: true)] }.all? { |klass| klass.model_config.frozen }
          freeze
        end

        # @return [Object] the value as that type stores it, or {INVALID}
        def coerce(value)
          return read(value) unless @max_depth

          hash, array, invalid, results = ::Hash, ::Array, INVALID, MADE # first, as in {#read}
          fiber = ::Thread.current # its [] and []= are the current Fiber's
          depth = fiber[DEPTH] || 0
          return invalid if depth > @max_depth

          fiber[DEPTH] = depth + 1
          begin
            # Each class has a reader of its own, so the first one asked twice about a value is inside two others.
            made = made_at(depth, fiber[results] ||= []) if depth > 1 && @repeats && (hash === value || array === value)
            found = made[value] if made
            if !found then read(value, made)
            elsif @frozen || invalid.equal?(found) then found
            else found.validate(value)
            end
          ensure
            fiber[DEPTH] = depth
            fiber[results] = nil if depth.zero?
          end
        end

        private

        def made_at(depth, depths)
          readers = depths[depth] ||= {}.compare_by_identity
          readers[self] ||= {}.compare_by_identity
        end

        # @param made [Hash, nil] where to keep the result, or the member that gave it
        def read(value, made = nil)
          refused = Failure # first, for YJIT ({Engines::Codegen::Emitter})
          members = @members
          i = 0
          while (member = members[i]) # no block: its frames are a level's share of a Fiber's stack
            result = member.validate(value)
            unless refused === result
              made[value] = @frozen ? result : member if made
              return result
            end
            i += 1
          end
          made[value] = INVALID if made
          INVALID
        end
      end
    end
  end
end

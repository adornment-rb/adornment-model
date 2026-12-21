# frozen_string_literal: true

module Adornment
  module Model
    # What each value kind is and which constraints it takes, how a constraint's declared value is
    # checked, stored and shown, and when a value meets it. Shared by {Field} (definition-time
    # checks of options and literal defaults), the {IR} (stored values) and the engines.
    module Constraints
      # A value kind: its Ruby type (nil for nested classes and lists), its constraints, and
      # whether a value must be finite (`finite_number`) or valid text (`string_unicode`), each
      # checked right after the type and before any constraint.
      Kind = Data.define(:type, :options, :finite, :text)

      NUMBER = %i[gt ge lt le in].freeze
      STRING = %i[min_length max_length pattern in].freeze
      # Time and Date: bounds of their own kind (`ge: Date.new(2020)`).
      TEMPORAL = %i[gt ge lt le].freeze

      # Value kind => {Kind}.
      KINDS = {
        integer: Kind.new(type: ::Integer, options: NUMBER, finite: false, text: false),
        float: Kind.new(type: ::Float, options: NUMBER, finite: true, text: false),
        string: Kind.new(type: ::String, options: STRING, finite: false, text: true),
        symbol: Kind.new(type: ::Symbol, options: %i[in].freeze, finite: false, text: false),
        boolean: Kind.new(type: Boolean, options: [].freeze, finite: false, text: false),
        # Exactly a Time or a Date ({Temporal}).
        time: Kind.new(type: ::Time, options: TEMPORAL, finite: false, text: false),
        date: Kind.new(type: ::Date, options: TEMPORAL, finite: false, text: false),
        # Every value, nil included: no type check, no constraints ({Any}).
        any: Kind.new(type: Any, options: [].freeze, finite: false, text: false),
        any_of: Kind.new(type: nil, options: %i[in].freeze, finite: false, text: false),
        dto: Kind.new(type: nil, options: [].freeze, finite: false, text: false),
        list: Kind.new(type: nil, options: %i[min_items max_items].freeze, finite: false, text: false),
        map: Kind.new(type: nil, options: %i[min_entries max_entries].freeze, finite: false, text: false)
      }.freeze

      # Scalar field type => value kind.
      SCALARS = KINDS.filter_map { |kind, k| [k.type, kind] if k.type }.to_h.freeze

      # How a constraint's declared value is checked (`check`, `expected` for the message),
      # stored (`store`: the value engines use) and shown in messages (`show`; `in:` as Pydantic's
      # `expected`, `'a' or 'b'`, which is also its error's `ctx`).
      Value = Data.define(:check, :expected, :store, :show)

      IDENTITY = :itself.to_proc
      INSPECT = :inspect.to_proc

      # Constraint value kind => {Value}.
      VALUES = {
        # A bound of a Time or Date field: a value of the field's own kind ({.value_of}).
        time: Value.new(check: ->(v) { Temporal.time?(v) }, expected: "a Time", store: ->(v) { Temporal.frozen(v) },
                        show: ->(v) { Temporal.iso(v) }),
        date: Value.new(check: ->(v) { Temporal.date?(v) }, expected: "a Date", store: ->(v) { Temporal.frozen(v) },
                        show: ->(v) { Temporal.iso(v) }),
        number: Value.new(check: ->(v) { ::Integer === v || (::Float === v && v.finite?) },
                          expected: "an Integer or a finite Float", store: IDENTITY, show: INSPECT),
        length: Value.new(check: ->(v) { ::Integer === v && v >= 0 }, expected: "a non-negative Integer",
                          store: IDENTITY, show: INSPECT),
        pattern: Value.new(check: ->(v) { ::Regexp === v }, expected: "a Regexp",
                           store: ->(v) { v.frozen? ? v : Regexp.new(v, timeout: v.timeout).freeze }, show: INSPECT),
        set: Value.new(check: ->(v) { (::Array === v || ::Set === v) && !v.empty? }, expected: "a non-empty Array or Set",
                       store: ->(v) { Set.new(v.map { |x| ::String === x && !x.frozen? ? x.dup.freeze : x }).freeze },
                       show: ->(v) { Messages.expected(v) })
      }.freeze

      # A constraint: the kind of its declared value, and whether a value of the field's exact
      # type meets it (`holds.(value, stored)`).
      Option = Data.define(:value, :holds)

      # Constraint option => {Option}, in the order checks run: the first failing one is the
      # value's error.
      OPTIONS = {
        gt: Option.new(value: :number, holds: ->(v, c) { v > c }),
        ge: Option.new(value: :number, holds: ->(v, c) { v >= c }),
        lt: Option.new(value: :number, holds: ->(v, c) { v < c }),
        le: Option.new(value: :number, holds: ->(v, c) { v <= c }),
        min_length: Option.new(value: :length, holds: ->(v, c) { v.length >= c }),
        max_length: Option.new(value: :length, holds: ->(v, c) { v.length <= c }),
        pattern: Option.new(value: :pattern, holds: ->(v, c) { c.match?(v) }),
        in: Option.new(value: :set, holds: ->(v, c) { c.include?(v) }),
        # A list's and a map's size read with Array's and Hash's own methods (never a subclass's).
        max_items: Option.new(value: :length, holds: ->(v, c) { List.size(v) <= c }),
        min_items: Option.new(value: :length, holds: ->(v, c) { List.size(v) >= c }),
        max_entries: Option.new(value: :length, holds: ->(v, c) { Map.size(v) <= c }),
        min_entries: Option.new(value: :length, holds: ->(v, c) { Map.size(v) >= c })
      }.freeze

      class << self
        # Whether `value` is exactly of the kind (an `in:` member, a literal default): an exact
        # String, a finite Float, `true` or `false` for Boolean, anything for Any.
        # @param kind [Symbol] a scalar kind
        # @param value [Object]
        # @return [Boolean]
        def member?(kind, value)
          return Temporal.member?(kind, value) if Temporal::KINDS.include?(kind)
          return true if kind == :any_of # its members decide when the class compiles

          type = KINDS.fetch(kind).type
          return true if type == Any
          return true.equal?(value) || false.equal?(value) if type == Boolean

          type === value && (type != ::String || value.instance_of?(::String)) && (type != ::Float || value.finite?)
        end

        # How the declared value of `option` is checked, stored and shown on a field of `kind`:
        # a bound of a Time or Date field is a value of that kind, every other one is the
        # option's own ({Option#value}).
        # @param kind [Symbol]
        # @param option [Symbol]
        # @return [Value]
        def value_of(kind, option)
          return VALUES.fetch(kind) if Temporal::KINDS.include?(kind) && KINDS.fetch(kind).options.include?(option)

          VALUES.fetch(OPTIONS.fetch(option).value)
        end

        # @param option [Symbol]
        # @param declared [Object] the constraint's value as declared (already checked)
        # @param pattern_timeout [Integer, Float, nil] the class's `pattern_timeout:`
        # @return [Object] the frozen value engines use (see {.pattern})
        def store(option, declared, pattern_timeout = nil)
          return pattern(declared, pattern_timeout) if option == :pattern
          return Temporal.frozen(declared) if Temporal.value?(declared)

          VALUES.fetch(OPTIONS.fetch(option).value).store.call(declared)
        end

        # @param option [Symbol]
        # @param declared [Object]
        # @return [String] the declared value as messages show it
        def show(option, declared)
          return Temporal.iso(declared) if Temporal.value?(declared)

          VALUES.fetch(OPTIONS.fetch(option).value).show.call(declared)
        end

        # Whether `value` (of the field's exact type) meets one constraint.
        # @param option [Symbol]
        # @param declared [Object]
        # @param value [Object]
        # @return [Boolean]
        def holds?(option, declared, value) = OPTIONS.fetch(option).holds.call(value, store(option, declared))

        # The Regexp a `pattern:` check matches with: the stored copy of the declared one, or, for
        # one that can backtrack and has no timeout of its own, a frozen copy with `default` (the
        # class's `pattern_timeout:`). A linear-time pattern is never given a timeout.
        # @param declared [Regexp]
        # @param default [Integer, Float, nil] seconds
        # @return [Regexp] frozen
        def pattern(declared, default)
          return VALUES.fetch(:pattern).store.call(declared) if default.nil? || declared.timeout || ::Regexp.linear_time?(declared)

          ::Regexp.new(declared, timeout: default).freeze
        end

        # Whether matching `regexp` has no time limit although it can backtrack catastrophically:
        # not linear-time, no timeout of its own, and no `Regexp.timeout` (read now).
        # @param regexp [Regexp]
        # @return [Boolean]
        def unbounded?(regexp) = regexp.timeout.nil? && ::Regexp.timeout.nil? && !::Regexp.linear_time?(regexp)
      end
    end
  end
end

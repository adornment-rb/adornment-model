# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # The conditions the generated code tests: a value's exact type, and each constraint. `%<v>s` is the
        # value's local variable, `%<c>s` the constraint's operand (a literal from {Literal.emit}, or a
        # reference into the {Table}). What a kind is and takes ({Constraints::KINDS}) and every message
        # ({Messages}) are shared by all engines.
        # @api private
        module Conditions
          # Kind => whether a value is of exactly that type. (A nested class and an `Any` have no such check.
          # Why a String's class is in a local variable: {Emitter}.)
          EXACT = {
            integer: "(::Integer === %<v>s)",
            float: "(::Float === %<v>s)",
            string: "((text = ::String) === %<v>s && %<v>s.instance_of?(text))",
            symbol: "(::Symbol === %<v>s)",
            boolean: "(true.equal?(%<v>s) || false.equal?(%<v>s))",
            # Exactly a Time or a Date ({Temporal.time?}): no subclass, no TimeWithZone.
            time: "MODEL_TEMPORAL.time?(%<v>s)",
            date: "MODEL_TEMPORAL.date?(%<v>s)",
            any_of: "(false)" # always read by its {AnyOf::Reader}
          }.freeze
          # What JSON.parse returned holds no String subclass.
          JSON_STRING = "(::String === %<v>s)"

          # Constraint option => the condition that must hold, in {Constraints::OPTIONS} order.
          CONSTRAINTS = {
            gt: "%<v>s > %<c>s",
            ge: "%<v>s >= %<c>s",
            lt: "%<v>s < %<c>s",
            le: "%<v>s <= %<c>s",
            min_length: "%<v>s.length >= %<c>s",
            max_length: "%<v>s.length <= %<c>s",
            pattern: "%<c>s.match?(%<v>s)",
            in: "%<c>s.include?(%<v>s)",
            # A list's and a map's size by Array's and Hash's own methods (never a subclass's).
            max_items: "MODEL_LIST.size(%<v>s) <= %<c>s",
            min_items: "MODEL_LIST.size(%<v>s) >= %<c>s",
            max_entries: "MODEL_MAP.size(%<v>s) <= %<c>s",
            min_entries: "MODEL_MAP.size(%<v>s) >= %<c>s"
          }.freeze

          # The operands printed as literals; the others are references into the {Table}.
          LITERAL = %i[number length].freeze

          class << self
            # @param kind [Symbol] a key of {EXACT}
            # @param var [String]
            # @param trusted [Boolean] the value is JSON.parse's
            # @return [String]
            def exact(kind, var, trusted:) = format(trusted && kind == :string ? JSON_STRING : EXACT.fetch(kind), v: var)

            # Whether a valid value of the kind may be mutable, and is stored as a frozen copy then.
            def freeze?(kind) = %i[string time date].include?(kind)

            # @param option [Symbol]
            # @param stored [Object] the IR's value (a Time or Date bound is no literal)
            # @return [Boolean] whether the option's operand is printed as a literal
            def literal?(option, stored) = LITERAL.include?(Constraints::OPTIONS.fetch(option).value) && !Temporal.value?(stored)
          end
        end
      end
    end
  end
end

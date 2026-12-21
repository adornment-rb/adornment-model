# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # The code templates the compiler turns into source: each value kind's exact check and each
        # constraint's condition. Templates use `%<v>s` for the value's local variable, `%<c>s` for
        # a constraint operand (a literal from {Literal.emit}, or a table reference). What a kind
        # is and takes ({Constraints::KINDS}) and every message ({Messages}) are shared.
        # @api private
        module Emitters
          # A value kind's code: its exact check, the check of a value JSON.parse returned (no
          # subclass can be one), and whether a valid value that is not frozen is copied and frozen.
          Scalar = Data.define(:key, :check, :trusted_check, :freeze_copy) do
            def initialize(trusted_check: nil, **fields) = super(trusted_check: trusted_check || fields.fetch(:check), **fields)

            # @return [Boolean] whether a non-finite value is a `not_finite` error
            def finite = Constraints::KINDS.fetch(key).finite
            # @return [Boolean] whether a value must be valid text
            def text = Constraints::KINDS.fetch(key).text
          end

          # IR value kind => emitter.
          BY_KIND = {
            integer: Scalar.new(key: :integer, check: "(::Integer === %<v>s)", freeze_copy: false),
            float: Scalar.new(key: :float, check: "(::Float === %<v>s)", freeze_copy: false),
            string: Scalar.new(key: :string, check: "(::String === %<v>s && %<v>s.instance_of?(::String))",
                               trusted_check: "(::String === %<v>s)", freeze_copy: true),
            symbol: Scalar.new(key: :symbol, check: "(::Symbol === %<v>s)", freeze_copy: false),
            boolean: Scalar.new(key: :boolean, check: "(true.equal?(%<v>s) || false.equal?(%<v>s))", freeze_copy: false),
            # Exactly a Time or a Date ({Temporal.time?}: no subclass, no TimeWithZone), frozen when kept.
            time: Scalar.new(key: :time, check: "MODEL_TEMPORAL.time?(%<v>s)", freeze_copy: true),
            date: Scalar.new(key: :date, check: "MODEL_TEMPORAL.date?(%<v>s)", freeze_copy: true),
            # Any: no check; the value is replaced by its frozen copy ({Frozen}).
            any_of: Scalar.new(key: :any_of, check: "(false)", freeze_copy: false), # always through its {AnyOf::Reader}
            any: Scalar.new(key: :any, check: nil, freeze_copy: false),
            # A nested class: validated by its own installed method.
            dto: Scalar.new(key: :dto, check: nil, freeze_copy: false),
            # A list (`[T]`): its items use the item kind's emitter.
            list: Scalar.new(key: :list, check: "(::Array === %<v>s)", freeze_copy: false),
            # A map: its keys and values use their kinds' emitters.
            map: Scalar.new(key: :map, check: "(::Hash === %<v>s)", freeze_copy: false)
          }.freeze
          NESTED = BY_KIND.fetch(:dto)
          LIST = BY_KIND.fetch(:list)
          MAP = BY_KIND.fetch(:map)

          # Constraint option => the condition that must hold, in {Constraints::OPTIONS} order.
          TESTS = {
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

          # Constraint value kinds printed into the source with {Literal.emit}; the others are
          # table references.
          LITERAL = %i[number length].freeze

          # @param option [Symbol]
          # @param stored [Object] the IR's value (a Time or Date bound goes through the table)
          # @return [Boolean] whether the option's operand is printed as a literal
          def self.literal?(option, stored = nil) = LITERAL.include?(Constraints::OPTIONS.fetch(option).value) && !Temporal.value?(stored)
        end

        # Emits the literal of a finite Integer or Float: the only declared values that are printed
        # into generated source. The printed text is checked against the literal grammar too, so a
        # redefined `Integer#inspect` or `Float#inspect` cannot smuggle code in.
        # @api private
        module Literal
          # Integer and Float literal text, as `inspect` prints finite values.
          INTEGER = /\A-?[0-9]+\z/
          FLOAT = /\A-?[0-9]+\.[0-9]+(?:e[+-][0-9]+)?\z/

          # @param value [Integer, Float] a finite number
          # @return [String] Ruby source that evaluates to `value`
          # @raise [DefinitionError] for any other value, or text that is not a plain literal
          def self.emit(value)
            grammar = if ::Integer === value then INTEGER
                      elsif ::Float === value && value.finite? then FLOAT
                      end
            raise DefinitionError, "not an emittable literal: #{value.class}" unless grammar

            text = value.inspect
            raise DefinitionError, "#{value.class}#inspect printed something that is not a literal" unless ::String === text && grammar.match?(text)

            text
          end
        end
      end
    end
  end
end

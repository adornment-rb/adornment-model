# frozen_string_literal: true

module Adornment
  module Model
    # Every error type (`code`) with its message and its `ctx`: the one table all engines report
    # from. The types and the wording are Pydantic v2's where Pydantic has the error
    # (`int_parsing`, "Input should be a valid integer, unable to parse string as an integer");
    # the rest are this gem's own (`symbol_type`, `duplicate_key`, `depth_exceeded`,
    # `pattern_timeout`, `validator_error`, `custom`). A message is formatted from the error's
    # `ctx` (`%<gt>s`), so both always agree; a Time or Date in `ctx` reads as ISO 8601.
    # `datetime_parsing` and `date_parsing` name the field's formats (`ctx: {format:}`) where
    # Pydantic names the parser's complaint: a field here may declare formats of its own.
    module Messages
      TEXT = {
        missing: "Field required",
        extra_forbidden: "Extra inputs are not permitted",
        int_type: "Input should be a valid integer",
        int_parsing: "Input should be a valid integer, unable to parse string as an integer",
        int_from_float: "Input should be a valid integer, got a number with a fractional part",
        float_type: "Input should be a valid number",
        float_parsing: "Input should be a valid number, unable to parse string as a number",
        finite_number: "Input should be a finite number",
        bool_type: "Input should be a valid boolean",
        bool_parsing: "Input should be a valid boolean, unable to interpret input",
        string_type: "Input should be a valid string",
        string_unicode: "Input should be a valid string, unable to parse raw data as a unicode string",
        symbol_type: "Input should be a valid symbol",
        datetime_type: "Input should be a valid datetime",
        datetime_parsing: "Input should be a valid datetime in the format %<format>s",
        date_type: "Input should be a valid date",
        date_parsing: "Input should be a valid date in the format %<format>s",
        model_type: "Input should be a valid dictionary or instance of %<class_name>s",
        list_type: "Input should be a valid list",
        dict_type: "Input should be a valid dictionary",
        union_type: "Input should match one of the accepted types",
        greater_than: "Input should be greater than %<gt>s",
        greater_than_equal: "Input should be greater than or equal to %<ge>s",
        less_than: "Input should be less than %<lt>s",
        less_than_equal: "Input should be less than or equal to %<le>s",
        string_too_short: "String should have at least %<min_length>s character%<plural>s",
        string_too_long: "String should have at most %<max_length>s character%<plural>s",
        string_pattern_mismatch: "String should match pattern '%<pattern>s'",
        pattern_timeout: "String took too long to match pattern '%<pattern>s'",
        literal_error: "Input should be %<expected>s",
        too_short: "%<field_type>s should have at least %<min_length>s item%<plural>s after validation",
        too_long: "%<field_type>s should have at most %<max_length>s item%<plural>s after validation",
        duplicate_key: "Key is the same as an earlier key after conversion",
        depth_exceeded: "Input is nested deeper than %<max_depth>s levels",
        json_invalid: "Invalid JSON",
        json_type: "JSON input should be a string",
        validator_error: "Validator %<validator>s raised %<error>s"
      }.freeze

      # The `model_type` message of a class's own input (`User.validate(nil)`): `validate` takes a
      # Hash, never an instance, so Pydantic's "or instance of User" is left out. Nested, the
      # message is {TEXT}'s: an instance of the class passes there.
      ROOT_MODEL_TYPE = "Input should be a valid dictionary"

      # A value kind's type error, when no coercion was tried or the value was not text.
      TYPE_CODES = { integer: :int_type, float: :float_type, string: :string_type, symbol: :symbol_type,
                     boolean: :bool_type, time: :datetime_type, date: :date_type, list: :list_type, map: :dict_type, any_of: :union_type }.freeze

      # Every type error a kind can give: the first without coercion, all of them with.
      COERCED_TYPE_CODES = { integer: %i[int_type int_parsing int_from_float finite_number].freeze,
                             float: %i[float_type float_parsing].freeze, boolean: %i[bool_type bool_parsing].freeze,
                             symbol: %i[symbol_type string_unicode].freeze, time: %i[datetime_type datetime_parsing].freeze,
                             date: %i[date_type date_parsing].freeze }.freeze

      # The parsing error of a Time or Date field: text that none of its formats reads.
      PARSING_CODES = { time: :datetime_parsing, date: :date_parsing }.freeze

      # Constraint option => its error type.
      CONSTRAINT_CODES = { gt: :greater_than, ge: :greater_than_equal, lt: :less_than, le: :less_than_equal,
                           min_length: :string_too_short, max_length: :string_too_long, pattern: :string_pattern_mismatch,
                           in: :literal_error, min_items: :too_short, max_items: :too_long, min_entries: :too_short,
                           max_entries: :too_long }.freeze

      # A value kind's name in definition errors (`default: must be an integer`); not an error message.
      TYPES = { integer: "an integer", float: "a float", string: "a string", symbol: "a symbol",
                boolean: "true or false", time: "a Time", date: "a Date", any: "any value", dto: "an object", list: "an array", map: "an object", any_of: "a value of one of its types" }.freeze

      # Who the `ctx` keys of the size errors name: Pydantic's `field_type`.
      FIELD_TYPES = { min_items: "List", max_items: "List", min_entries: "Dictionary", max_entries: "Dictionary" }.freeze

      MODULE_NAME = ::Module.instance_method(:name)
      private_constant :MODULE_NAME

      class << self
        # @param code [Symbol] a key of {TEXT}
        # @param ctx [Hash, nil] the error's context; a count's `plural` is derived, never stored
        # @return [String] frozen
        def message(code, ctx = nil)
          text = TEXT.fetch(code)
          return text unless ctx && text.include?("%<")

          count = ctx[:min_length] || ctx[:max_length]
          shown = ctx.any? { |_, value| Temporal.value?(value) } ? ctx.transform_values { |value| Temporal.value?(value) ? Temporal.iso(value) : value } : ctx
          format(text, **shown, plural: count == 1 ? "" : "s").freeze
        end

        # @param option [Symbol] a constraint option
        # @param stored [Object] the IR's final value (`constraints:`)
        # @param shown [String] the IR's display text (`shown:`)
        # @return [Array(Symbol, Hash)] the error type and its frozen `ctx`
        def constraint(option, stored, shown)
          code = CONSTRAINT_CODES.fetch(option)
          ctx = case option
                when :gt, :ge, :lt, :le then { option => stored }
                when :min_length, :max_length then { option => stored }
                when :pattern then { pattern: stored.source }
                when :in then { expected: shown }
                else { field_type: FIELD_TYPES.fetch(option), (option.start_with?("min") ? :min_length : :max_length) => stored }
                end
          [code, ctx.freeze]
        end

        # The `ctx` of a pattern's `pattern_timeout`.
        # @param stored [Regexp]
        # @return [Hash] frozen
        def timeout(stored) = { pattern: stored.source }.freeze

        # The type error of a value that failed a kind's type check (and its coercion, when
        # `coerced`). Only `Module#===` and the exact class's own methods run on the value:
        # a String with broken text is `string_unicode` for a Symbol, a parsing error otherwise;
        # an Integer other than 1 and 0 is `bool_parsing` (Pydantic's).
        # @param kind [Symbol]
        # @param coerced [Boolean] whether a coercer was tried
        # @param value [Object] the value as given
        # @return [Symbol]
        def type_code(kind, coerced, value)
          return TYPE_CODES.fetch(kind) unless coerced && COERCED_TYPE_CODES.key?(kind)

          case kind
          when :integer
            if ::String === value then :int_parsing
            elsif ::Float === value then value.finite? ? :int_from_float : :finite_number
            else :int_type
            end
          when :float then ::String === value ? :float_parsing : :float_type
          when :boolean then ::String === value || ::Integer === value ? :bool_parsing : :bool_type
          when :symbol then ::String === value ? :string_unicode : :symbol_type
          when :time, :date then ::String === value ? PARSING_CODES.fetch(kind) : TYPE_CODES.fetch(kind)
          end
        end

        # The `ctx` of a type error: a Time or Date field's parsing error names its formats.
        # @param kind [Symbol]
        # @param code [Symbol]
        # @param formats [Array<Symbol, String>, nil] the field's formats
        # @return [Hash, nil] frozen
        def type_ctx(kind, code, formats)
          return nil unless PARSING_CODES[kind] == code

          { format: Temporal.show(formats || Temporal::DEFAULT) }.freeze
        end

        # @return [Array<Symbol>] every type error {.type_code} can give for `kind`
        def type_codes(kind, coerced) = coerced && COERCED_TYPE_CODES.key?(kind) ? COERCED_TYPE_CODES.fetch(kind) : [TYPE_CODES.fetch(kind)]

        # The `ctx` of a class's `model_type`: its name by Module#name (a class may override `name`).
        # @param klass [Class]
        # @return [Hash] frozen
        def model(klass) = { class_name: MODULE_NAME.bind_call(klass) || "an anonymous model" }.freeze

        # `in:` as Pydantic's `expected`: `'admin' or 'user'`, `1, 2 or 3`. Strings are quoted
        # with single quotes unless they hold one or need an escape (then `inspect`'s).
        # @param values [Enumerable]
        # @return [String] frozen
        def expected(values)
          shown = values.map { |value| ::String === value ? quote(value) : value.inspect }
          (shown.size == 1 ? shown.first : "#{shown[0...-1].join(', ')} or #{shown.last}").freeze
        end

        private

        def quote(string)
          inspected = string.inspect
          inner = inspected[1...-1]
          string.include?("'") || inner != string ? inspected : "'#{string}'"
        end
      end
    end
  end
end

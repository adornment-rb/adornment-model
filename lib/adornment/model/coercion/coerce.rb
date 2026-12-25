# frozen_string_literal: true

module Adornment
  module Model
    # Text: ASCII-only (in any ASCII-compatible encoding) or valid UTF-8. Anything else, broken bytes
    # or another encoding (UTF-16, non-ASCII Latin-1), is an `invalid_encoding` error for String
    # fields and a type error for the coercers, which check text before any regexp, Float() or
    # to_sym: none of those can raise on what reaches them.
    module Text
      # @param string [String] an exact String (generated code), or any String (coercers copy
      #   subclasses first)
      # @return [Boolean]
      def self.valid?(string) = string.ascii_only? || (string.encoding.equal?(::Encoding::UTF_8) && string.valid_encoding?)

      KERNEL_CLASS = ::Kernel.instance_method(:class)
      MODULE_NAME = ::Module.instance_method(:name)
      private_constant :KERNEL_CLASS, :MODULE_NAME

      # A path element as it reads in a message, whatever the input put there: an undeclared key in
      # UTF-16 is dumped, an object is named by its class; no method of the element is called.
      # @param element [Object]
      # @return [String]
      def self.render(element)
        case element
        when ::Symbol, ::Integer then element.to_s
        when Input::OtherKey then render(element.key)
        when ::String
          copy = ::String.new(element)
          valid?(copy) ? copy : copy.dump
        when ::Kernel then "#<#{MODULE_NAME.bind_call(KERNEL_CLASS.bind_call(element)) || 'object'}>"
        else "#<BasicObject>"
        end
      end
    end

    # What a coercer returns when the value cannot be coerced.
    INVALID = Object.new
    def INVALID.inspect = "Adornment::Model::INVALID"
    INVALID.freeze

    # Coercion rules, one frozen table per mode: type kind (see {IR}) => coercer. Types are tested
    # with `T === value` (Module#===), never with a method of the value, which may override it. A coercer's `coerce(value)`
    # is called only when the value failed the type's exact check, and returns the coerced value
    # (frozen, for strings) or {INVALID}. A type missing from a mode's table is not coerced in that
    # mode. Changing the rules means swapping a table; the generated code does not change.
    module Coerce
      # Integer text.
      INTEGER_TEXT = /\A[+-]?[0-9]+\z/
      # The longest Integer text that is read, in bytes: the time to read one grows faster than its length (ten
      # million digits take eight seconds). The modulus of a 16384-bit key has under 5 000 digits.
      INTEGER_TEXT_SIZE = 10_000
      # Float text (digits on either side of the point, optional exponent).
      FLOAT_TEXT = /\A[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?\z/
      # Boolean text, in ASCII letters of either case.
      TRUE_TEXT = %w[true 1 on yes t y].freeze
      FALSE_TEXT = %w[false 0 off no f n].freeze
      # Every spelling of those words (`true`, `True`, `tRUE`, ...) => its value: text is looked up once,
      # whatever it is. Only these Strings are equal to a key: no non-ASCII letter, broken byte or
      # other encoding (UTF-16) is, and neither is a word with anything after it.
      BOOLEAN_TEXT = { true => TRUE_TEXT, false => FALSE_TEXT }.each_with_object({}) do |(value, words), table|
        words.each do |word|
          first, *rest = word.chars.map { |char| [char, char.upcase].uniq }
          first.product(*rest) { |letters| table[letters.join.freeze] = value }
        end
      end.freeze
      # The longest of them, in bytes: longer text is not hashed.
      BOOLEAN_TEXT_SIZE = BOOLEAN_TEXT.each_key.map(&:bytesize).max

      # A String subclass as a plain String (C-level copy): coercers never call a subclass's methods.
      def self.plain(string)
        text = ::String # first, for YJIT ({Engines::Codegen::Emitter})
        string.instance_of?(text) ? string : text.new(string)
      end

      # Integer from integer text or an integral finite Float.
      module LaxInteger
        def self.coerce(value)
          if ::String === value
            value = Coerce.plain(value)
            value.bytesize <= INTEGER_TEXT_SIZE && Text.valid?(value) && INTEGER_TEXT.match?(value) ? value.to_i : INVALID
          elsif ::Float === value
            value.finite? && value == value.floor ? value.to_i : INVALID
          else
            INVALID
          end
        end
      end

      # Float from an Integer or float text. The result may be Infinity (`10**400`, "1e400"): the
      # generated check after coercion reports it as `not_finite`.
      module LaxFloat
        def self.coerce(value)
          return value.to_f if ::Integer === value
          return INVALID unless ::String === value

          value = Coerce.plain(value)
          return INVALID unless Text.valid?(value) && FLOAT_TEXT.match?(value)

          # Before Ruby 3.4, Float() wants digits on both sides of the point: ".5" => "0.5",
          # "5." => "5.0"; the rewrite runs only when Float() refuses the text.
          Float(value, exception: false) || Float(value.sub(/\A([+-]?)\./, '\10.').sub(/\.(?![0-9])/, ".0"))
        end
      end

      # String from a String subclass or a Symbol (frozen copies).
      module LaxString
        def self.coerce(value)
          if ::String === value then ::String.new(value).freeze
          elsif ::Symbol === value then value.name
          else INVALID
          end
        end
      end

      # Boolean in lax mode: the Integers 1 and 0, and boolean text ({BOOLEAN_TEXT}: one lookup, no
      # allocation; a String subclass is looked up as a plain copy, so its own `hash` and `eql?` never run).
      module LaxBoolean
        def self.coerce(value)
          if ::Integer === value
            return true if 1.equal?(value)

            return 0.equal?(value) ? false : INVALID
          end
          return INVALID unless ::String === value

          value = Coerce.plain(value)
          return INVALID if value.bytesize > BOOLEAN_TEXT_SIZE

          found = BOOLEAN_TEXT[value]
          nil.equal?(found) ? INVALID : found
        end
      end

      # Symbol from a String.
      module LaxSymbol
        def self.coerce(value)
          return INVALID unless ::String === value

          value = Coerce.plain(value)
          Text.valid?(value) ? value.to_sym : INVALID
        end
      end

      # Float from an Integer: JSON has one kind of number, and `1` is how most writers write 1.0.
      module JsonFloat
        def self.coerce(value) = ::Integer === value ? value.to_f : INVALID
      end

      # An Integer map key from JSON: JSON.parse gives every object key as a String (or, with
      # `keys: :symbol`, a Symbol), so a map's keys are converted in both modes.
      module JsonIntegerKey
        def self.coerce(value) = LaxInteger.coerce(::Symbol === value ? value.name : value)
      end

      # `mode: :lax`.
      LAX = { integer: LaxInteger, float: LaxFloat, string: LaxString, boolean: LaxBoolean,
              symbol: LaxSymbol }.freeze
      # `mode: :strict`: exact types only.
      STRICT = {}.freeze
      # `mode: :strict` on the JSON path: what JSON has no other way to write (a Time and a Date too, see {.for}).
      STRICT_JSON = { float: JsonFloat, symbol: LaxSymbol }.freeze
      # Mode => table. A class's `mode:` is one of the first two.
      TABLES = { lax: LAX, strict: STRICT, strict_json: STRICT_JSON }.freeze
      # Map key kind => its coercer on the JSON path, in both modes (JSON object keys are Strings, or
      # Symbols with `keys: :symbol`).
      JSON_KEYS = { string: LaxString, integer: JsonIntegerKey, symbol: LaxSymbol }.freeze

      # The coercer of a value of type `node` (an IR or {Field#node} type node), or nil for none.
      # A Time or Date field reads text in its formats ({Temporal::Parser}) in lax mode, and in
      # strict mode only on the JSON path, where text is all JSON has for
      # them; an `AnyOf` reads what JSON writes for its types ({AnyOf::Reader}) in the same places; every
      # other kind takes its mode's table.
      # @param node [Hash]
      # @param mode [Symbol] a key of {TABLES}
      # @param json [Boolean] whether the value comes from JSON.parse
      # @param casing [Symbol, nil] the casing an `AnyOf`'s model members read ({Casing})
      # @return [#coerce, nil]
      def self.for(node, mode, json, casing: nil)
        kind = node[:kind]
        mode = :strict_json if json && mode == :strict
        return AnyOf::Reader.of(node, written: mode != :strict, json: json, casing: casing || :declared) if kind == :any_of
        return TABLES.fetch(mode)[kind] unless Temporal::KINDS.include?(kind)

        Temporal::Parser.new(kind, node[:format] || Temporal::DEFAULT) unless mode == :strict
      end

      # The same for a map's key: JSON has only String keys, so they are converted in both modes there.
      # @return [#coerce, nil]
      def self.for_key(node, mode, json) = (json || mode == :strict_json ? JSON_KEYS : TABLES.fetch(mode))[node[:kind]]

      # Whether what a coercer refuses can be text it could not read, which is an error of its own
      # ({Messages.type_code}).
      # @param coercer [#coerce, nil]
      # @return [Boolean]
      def self.reads_text?(coercer) = !coercer.nil? && !JsonFloat.equal?(coercer)
    end
  end
end

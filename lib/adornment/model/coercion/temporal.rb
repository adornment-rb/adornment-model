# frozen_string_literal: true

require "date"
require "time" # Time#xmlschema: core from Ruby 3.4, the time library before

module Adornment
  module Model
    # `Time` and `Date` fields: Ruby's own classes, declared as `Field Time` and `Field Date` like
    # `Field Integer`. Values are exact `::Time` and `::Date` instances, stored frozen.
    #
    # Text becomes a value through Ruby's own field parsers (`Date._iso8601`, `Date._httpdate`,
    # `Date._rfc2822`, `Date._strptime`), which return the fields they read, never a rolled-over
    # date. {Parser} builds the value from them only when the text matched completely and names a
    # real calendar day and clock time: `2026-02-30` and `24:00` are errors (Ruby's `Time.iso8601`
    # would answer March 2 and the next day). Text with no offset is UTC, never the server's zone,
    # and ISO 8601 text needs a four-digit year (Ruby's parser would expand `26-10-25`).
    #
    # `format:` declares what text a field accepts, tried in order: `:iso8601` (the default),
    # `:httpdate`, `:rfc2822`, `:unix` (seconds since the epoch, as text or a number; Time only),
    # or a strptime pattern (`"%d/%m/%Y"`). Nothing else is guessed. A pattern is checked where it
    # is declared: it must read back every part of a sample value ({SAMPLE}): year, month and day,
    # and for a Time the hour too.
    module Temporal
      # The value kinds ({Constraints::KINDS}).
      KINDS = %i[time date].freeze
      # Named formats => the kinds that take them.
      NAMED = { iso8601: KINDS, httpdate: %i[time].freeze, rfc2822: %i[time].freeze, unix: %i[time].freeze }.freeze
      # What a field accepts without `format:`.
      DEFAULT = %i[iso8601].freeze
      # Longer text is no date in any format (Date._iso8601 refuses more than 128 characters).
      MAX_TEXT = 128
      # Years a parsed value may have: ISO 8601 output writes four digits.
      YEARS = (1..9999)
      # A pattern must read this back (day 25, hour 13: a day/month swap or a 12-hour clock without
      # %p cannot pass), and examples in JSON Schema are this value written in each format.
      SAMPLE = ::Time.utc(2026, 10, 25, 13, 45, 30).freeze
      # Seconds since the epoch, as text.
      UNIX_TEXT = /\A[+-]?[0-9]+(?:\.[0-9]+)?\z/
      # ISO 8601 text starts with the whole year.
      FULL_YEAR = /\A[0-9]{4}-/
      # Whitespace around the text, which Ruby's parsers of the named formats skip.
      PADDED = /\A\s|\s\z/
      # A day every calendar year has, as `2026-10-25`. February 29 is left to Ruby's own parser.
      DAY = /(?!0000)[0-9]{4}-(?:(?:0[1-9]|1[0-2])-(?:0[1-9]|1[0-9]|2[0-8])|(?:0[13-9]|1[0-2])-(?:29|30)|(?:0[13578]|1[02])-31)/
      # The ISO 8601 text nearly every API sends (RFC 3339): `2026-10-25`, and
      # `2026-10-25T13:45:30Z` with an optional fraction and an optional `Z` or offset. What matches is
      # a real day and time, so {Parser} builds the value straight from it.
      PLAIN_DATE = /\A#{DAY}\z/
      PLAIN_TIME = /\A#{DAY}T(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]{1,9})?(?:Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])?\z/

      # Module's own `===` (C-level, allocation-free): ActiveSupport redefines `Time.===` to match
      # TimeWithZone, which is not a Time.
      MODULE_EQQ = ::Module.instance_method(:===)
      private_constant :MODULE_EQQ

      class << self
        # Exactly a Time: no subclass, and not ActiveSupport::TimeWithZone. As for String fields,
        # only a real Time is asked `instance_of?`; nothing else of the value runs.
        # @param value [Object]
        # @return [Boolean]
        def time?(value) = MODULE_EQQ.bind_call(::Time, value) && value.instance_of?(::Time)

        # Exactly a Date (a DateTime is a Date subclass, and is not one here).
        # @param value [Object]
        # @return [Boolean]
        def date?(value) = MODULE_EQQ.bind_call(::Date, value) && value.instance_of?(::Date)

        # @param value [Object]
        # @return [Boolean] whether `value` is exactly a Time or a Date
        def value?(value) = time?(value) || date?(value)

        # @param kind [Symbol] `:time` or `:date`
        # @param value [Object]
        # @return [Boolean] whether `value` is exactly of the kind
        def member?(kind, value) = kind == :time ? time?(value) : date?(value)

        # @param value [Time, Date] exactly a Time or a Date
        # @return [Time, Date] the value itself when frozen, else a frozen copy (Time#localtime
        #   changes a Time in place)
        def frozen(value) = value.frozen? ? value : value.dup.freeze

        # ISO 8601, as JSON output writes a value: `2026-10-25T13:45:30Z` (UTC), with the offset
        # otherwise, and microseconds only when the time has a fraction; a Date as `2026-10-25`.
        # @param value [Time, Date]
        # @return [String]
        def iso(value)
          return value.iso8601 if date?(value)

          value.subsec.zero? ? value.xmlschema : value.xmlschema(6)
        end

        # The formats of a field, checked: `format:` as declared (a format or a list of them), or
        # nil for the default.
        # @param kind [Symbol]
        # @param given [Symbol, String, Array, nil]
        # @return [Array<Symbol, String>] frozen
        # @raise [DefinitionError]
        def formats(kind, given)
          return DEFAULT if given.nil?

          list = given.is_a?(Array) ? given : [given]
          raise DefinitionError, "format: takes a format or a list of them, got #{given.inspect}" if list.empty?

          list.each { |format| check_format(kind, format) }
          repeated = list.tally.select { |_, count| count > 1 }.keys
          raise DefinitionError, "format: lists #{repeated.map(&:inspect).join(', ')} more than once" unless repeated.empty?

          list.map { |format| ::String === format ? -format : format }.freeze
        end

        # The formats as messages show them: `ISO 8601`, `%d/%m/%Y or ISO 8601`.
        # @param formats [Array<Symbol, String>]
        # @return [String] frozen
        def show(formats)
          names = formats.map { |format| ::String === format ? format : SHOWN.fetch(format) }
          (names.size == 1 ? names.first : "#{names[0...-1].join(', ')} or #{names.last}").freeze
        end

        # {SAMPLE} (or its day) written in `format`.
        # @param kind [Symbol]
        # @param format [Symbol, String]
        # @return [String, Integer]
        def example(kind, format) = write(kind == :date ? SAMPLE.to_date : SAMPLE, format)

        # A value written in one of the formats a field reads (a Time in UTC for the HTTP and mail
        # formats, which carry no other zone).
        # @param value [Time, Date]
        # @param format [Symbol, String]
        # @return [String, Integer]
        def write(value, format)
          case format
          when :iso8601 then iso(value)
          when :httpdate then value.getutc.httpdate
          when :rfc2822 then value.rfc2822
          when :unix then value.to_i
          else value.strftime(format)
          end
        end

        # A Time or a Date from the fields one of Ruby's parsers read, or nil when they are not a
        # complete, real value: text left over, a part missing, a day the calendar does not have,
        # a clock time past 23:59:59, a zone Ruby does not know, a year outside {YEARS}. A Date
        # also refuses a time of day other than midnight.
        # @param kind [Symbol]
        # @param fields [Hash, nil]
        # @return [Time, Date, nil] frozen
        def build(kind, fields)
          return nil if fields.nil? || fields.empty? || fields.key?(:leftover)
          return (kind == :time ? from_seconds(fields[:seconds]) : nil) if fields.key?(:seconds)

          year, month, day = fields.values_at(:year, :mon, :mday)
          return nil unless year && month && day && YEARS.cover?(year) && ::Date.valid_date?(year, month, day)

          hour, minute, second, fraction = fields.values_at(:hour, :min, :sec, :sec_fraction)
          return nil unless (hour || 0) < 24 && (minute || 0) < 60 && (second || 0) < 60
          return (hour.to_i | minute.to_i | second.to_i).zero? && (fraction.nil? || fraction.zero?) ? ::Date.new(year, month, day).freeze : nil if kind == :date
          return nil if hour.nil? || (fields.key?(:zone) && fields[:offset].nil?)

          seconds = fraction ? (second || 0) + fraction : (second || 0)
          offset = fields[:offset]
          ::Time.new(year, month, day, hour, minute || 0, seconds, offset.nil? || offset.zero? ? "UTC" : offset).freeze
        rescue ::ArgumentError, ::RangeError
          nil
        end

        # A UTC Time at `seconds` since the epoch (an Integer, a finite Float or a Rational), or nil
        # outside {YEARS}.
        # @return [Time, nil] frozen
        def from_seconds(seconds)
          return nil if seconds.nil? || (::Float === seconds && !seconds.finite?)

          time = ::Time.at(seconds, in: "UTC")
          YEARS.cover?(time.year) ? time.freeze : nil
        rescue ::ArgumentError, ::RangeError, ::TypeError
          nil
        end

        private

        def check_format(kind, format)
          if ::Symbol === format
            takes = NAMED[format]
            raise DefinitionError, "format: unknown format #{format.inspect}; known: #{NAMED.keys.map(&:inspect).join(', ')} or a strptime String" unless takes
            raise DefinitionError, "format: #{format.inspect} is for Time fields, not Date" unless takes.include?(kind)

            return
          end
          raise DefinitionError, "format: takes Symbols (#{NAMED.keys.map(&:inspect).join(', ')}) and strptime Strings, got #{format.inspect}" unless ::String === format

          read = build(kind, ::Date._strptime(example(kind, format), format))
          expected = kind == :date ? SAMPLE.to_date : SAMPLE
          same = read && (kind == :date ? read == expected : read.to_date == expected.to_date && read.hour == expected.hour)
          return if same

          parts = kind == :date ? "year, month and day" : "year, month, day and hour (with %p for a 12-hour clock)"
          raise DefinitionError, "format: #{format.inspect} cannot read a whole #{kind == :date ? 'Date' : 'Time'}: " \
                                 "it must read the #{parts}"
        end
      end

      # Named formats as messages show them.
      SHOWN = { iso8601: "ISO 8601", httpdate: "HTTP date", rfc2822: "RFC 2822", unix: "Unix time" }.freeze

      # The coercer of a Time or Date field: text in one of the field's formats, and numbers when
      # it takes `:unix`. A coercer runs only on a value that failed the exact check, so a Time or a
      # Date never reaches it. Frozen; one per field position.
      class Parser
        # @return [Symbol]
        attr_reader :kind
        # @return [Array<Symbol, String>]
        attr_reader :formats

        # @param kind [Symbol]
        # @param formats [Array<Symbol, String>] checked ({Temporal.formats})
        def initialize(kind, formats)
          @kind = kind
          @formats = formats
          @unix = formats.include?(:unix)
          freeze
        end

        # @param value [Object] a value that is not exactly of the kind
        # @return [Time, Date, Object] the frozen value, or {INVALID}
        def coerce(value)
          if ::String === value
            text = Coerce.plain(value)
            return INVALID unless text.bytesize <= MAX_TEXT && Text.valid?(text)

            @formats.each do |format|
              parsed = parse(text, format)
              return parsed if parsed
            end
            INVALID
          elsif @unix && (::Integer === value || ::Float === value)
            Temporal.from_seconds(value) || INVALID
          else
            INVALID
          end
        end

        private

        def parse(text, format)
          return if ::Symbol === format && PADDED.match?(text)

          case format
          # A four-digit year first: Ruby's parser would expand `26-10-25` to 2026, a guess.
          when :iso8601 then plain(text) || (Temporal.build(@kind, ::Date._iso8601(text)) if FULL_YEAR.match?(text))
          when :httpdate then Temporal.build(@kind, ::Date._httpdate(text))
          when :rfc2822 then Temporal.build(@kind, ::Date._rfc2822(text))
          when :unix then Temporal.from_seconds(text.include?(".") ? text.to_r : text.to_i) if UNIX_TEXT.match?(text)
          else Temporal.build(@kind, ::Date._strptime(text, format))
          end
        rescue ::ArgumentError
          nil
        end

        # The value of {PLAIN_DATE} or {PLAIN_TIME} text, the same one {Temporal.build} gives, about
        # three times faster; nil for any other text.
        def plain(text)
          if @kind == :date
            ::Date.new(text.byteslice(0, 4).to_i, text.byteslice(5, 2).to_i, text.byteslice(8, 2).to_i).freeze if PLAIN_DATE.match?(text)
          elsif PLAIN_TIME.match?(text)
            time = ::Time.new(text, in: "UTC") # the text's own offset, when it has one, wins
            (time.utc_offset.zero? ? time.utc : time).freeze # `+00:00` is UTC, as `Z` is
          end
        end
      end
    end
  end
end

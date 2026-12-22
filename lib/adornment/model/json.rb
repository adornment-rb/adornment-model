# frozen_string_literal: true

require "json"

module Adornment
  module Model
    # The parsing step of `validate_json`. What JSON.parse returns is plain data: exact Hashes
    # (no default, no default proc, no identity keys), Arrays and Strings, Integers, Floats, true,
    # false, nil. The generated `__model_json_*` methods trust that, and skip the entry guard and the
    # subclass copies of `validate`. They keep the text check: JSON.parse returns Strings that are
    # not valid UTF-8 for raw broken bytes (json 2.7, 2.9, 3.1) and for a lone `\udc00` escape
    # (2.7, 2.9).
    # @api private
    module JSONInput
      # The nodes of a source that is not a String.
      NOT_STRING = [Error.of([].freeze, :json_type)].freeze
      # The path of the document's own errors.
      ROOT = [].freeze

      # JSON.parse with no options (string keys) or one literal keyword (symbol keys): json 3.1
      # takes keyword arguments, and `**options`, even empty, measured ~40 ns slower per call
      # (BENCHMARKS.md, "validate_json"). No `freeze: true`: frozen parsing saves the string
      # copies but measured no faster, and costs a keyword.
      #
      # A duplicate key is `json_invalid` on every supported json: json 3 rejects it by default;
      # json 2.13 to 2.x keeps the last value unless given `allow_duplicate_key: false` (one more
      # literal keyword, ~85 ns per call, on those versions only). Older json cannot reject it
      # cheaply, so the gem requires json >= 2.13.
      # Read from the major version, so loading needs no RubyGems (`ruby --disable-gems`).
      KEEPS_DUPLICATES = ::JSON::VERSION.split(".").first.to_i < 3
      # @param source [Object]
      # @param symbolize [Boolean] whether object keys become Symbols
      # @param klass [Class] the class validating the document (the Failure's)
      # @return [Object] the parsed document, or a {Failure} holding `source`: `json_type` for a
      #   source that is not a String; `json_invalid` (`ctx`: the parser's message) for one that is
      #   not JSON, including documents nested deeper than JSON.parse's max_nesting (100) and
      #   documents with a duplicate key. JSON.parse never returns a Failure.
      def self.parse(source, symbolize, klass)
        return Failure.new(NOT_STRING, source, klass, symbolize ? :symbol : :string) unless ::String === source

        text = Coerce.plain(source)
        if KEEPS_DUPLICATES
          symbolize ? ::JSON.parse(text, symbolize_names: true, allow_duplicate_key: false) : ::JSON.parse(text, allow_duplicate_key: false)
        else
          symbolize ? ::JSON.parse(text, symbolize_names: true) : ::JSON.parse(text)
        end
      rescue ::JSON::ParserError, ::EncodingError => e
        Failure.new([Error.of(ROOT, :json_invalid, { error: e.message.freeze }.freeze)], source, klass, symbolize ? :symbol : :string)
      end
    end

    # JSON text of plain data and model values: what `JSON.generate` writes, except that a Time
    # or a Date is ISO 8601 (`2026-10-25T13:45:30Z`, `2026-10-25`; {Temporal.iso}) instead of
    # `Time#to_s`. Every other value is written by `JSON.generate` itself (its `to_json`, or its
    # `to_s`; a non-finite Float raises `JSON::GeneratorError`), so nothing else changes and no
    # core class is patched. {InstanceMethods#to_json} and adornment-api write through it.
    module JSONOutput
      AS_JSON = proc do |value, key|
        if key then value.to_s
        elsif Temporal.value?(value) then Temporal.iso(value)
        else ::JSON::Fragment.new(::JSON.generate(value))
        end
      end
      CODER = ::JSON::Coder.new(&AS_JSON)

      # Before json 2.15.2 a Coder counts the nesting of all its calls together, and an error leaves the
      # count where it was: after one value that contains itself, every later call would raise
      # JSON::NestingError. There each call gets a Coder of its own.
      SHARES_DEPTH = (::JSON::VERSION.split(".").map(&:to_i) <=> [2, 15, 2]).negative?

      # @param value [Object] plain data (a model's `to_h`), Times and Dates included
      # @return [String]
      # @raise [JSON::GeneratorError] for a value JSON cannot hold (NaN, Infinity)
      def self.generate(value) = (SHARES_DEPTH ? ::JSON::Coder.new(&AS_JSON) : CODER).dump(value)
    end
  end
end

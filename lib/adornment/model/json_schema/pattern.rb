# frozen_string_literal: true

require "strscan"

module Adornment
  module Model
    module JSONSchema
      # A Ruby Regexp as an ECMA-262 pattern, which is what JSON Schema's `pattern` holds. Most syntax
      # is the same in both; what only Ruby has is written the other way where there is one:
      #
      #   \A \z \Z    ^ $ $              (outside character classes)
      #   \h \H       [0-9a-fA-F] [^0-9a-fA-F]
      #   {,3}        {0,3}
      #   (?-mix:     (?:                (a Regexp inside another: /\A#{WORD}\z/)
      #   \@  a{      @  a\{             (ECMA-262 escapes its syntax characters, and no others)
      #
      # A Regexp with anything else has no pattern: a flag (`/i`, `/m`, `/x`), `[[:alpha:]]`,
      # `\p{Greek}`, `(?>...)`, `a++`, `[a-z&&[^aeiou]]`, two groups of one name, a class that opens
      # with `]` (`[^]a]`: ECMA-262 closes it there), a quantifier on what matches no character
      # (`(?=a)*`, `\b+`, `^*`: ECMA-262 refuses those). A schema without it says less and is right;
      # one with half of it would refuse values that `validate` accepts.
      #
      # These differences are left: `^` and `$` match at every line in Ruby, and `\Z` also before a
      # last line break; `\b` takes "é" for a letter there; `\s` and `.` differ for a few characters
      # (a no-break space, `\r`).
      # @api private
      class Pattern
        FLAGS = ::Regexp::IGNORECASE | ::Regexp::EXTENDED | ::Regexp::MULTILINE
        HEX = "0-9a-fA-F"
        SYNTAX_CHARACTERS = "^$\\.*+?()[]{}|/"

        # Alike in both, inside a character class and outside.
        ESCAPE = /\\(?:[dDwWsStnrfv]|x[0-7]\h|u\h{4}|[pP]\{(?:L[ulmto]?|M[nce]?|N[dlo]?|P[cdseifo]?|S[mcko]?|Z[slp]?|C[cfson]?)\})/
        # Alike in both outside: characters and references.
        ALIKE = /[^\\\[\]{}()*+?^$]+|\\(?:[1-9](?!\d)|k<[A-Za-z_]\w*>)/
        # What matches no character, and so takes no quantifier in ECMA-262.
        ASSERTION = /[\^$]|\\[bB]/
        GROUP = /\((?:\?(?::|<?[=!]|<[A-Za-z_]\w*>)|(?!\?))/
        LOOKAROUND = /\A\(\?<?[=!]/
        # `{2}?` is `(?:{2})?` in Ruby, and `*+` possessive.
        QUANTIFIER = /(?:(?:[*+?]|\{\d+,\d*\}|\{,\d+\})\??|\{\d+\})(?![*+?{])/
        BRACE = /\{(?!(?:\d+(?:,\d*)?|,\d+)\})|[\]}]/
        private_constant :FLAGS, :HEX, :SYNTAX_CHARACTERS, :ESCAPE, :ALIKE, :ASSERTION, :GROUP, :LOOKAROUND, :QUANTIFIER, :BRACE

        # @param regexp [Regexp]
        # @return [String, nil]
        def self.translate(regexp)
          return if regexp.options.anybits?(FLAGS) || regexp.named_captures.any? { |_, groups| groups.size > 1 }

          new(regexp.source).translate
        end

        def initialize(source)
          @source = ::StringScanner.new(source)
          @groups = []      # whether each open group is a lookaround
          @asserted = false # whether the last token matches no character
        end

        def translate
          out = +""
          out << (token || return) until @source.eos?
          out
        end

        private

        def token
          asserted = @asserted
          @asserted = false
          @source.scan(ALIKE) || @source.scan(ESCAPE) || assertion || open || close || hex || (quantifier unless asserted) ||
            character_class || escaped("") || @source.scan(BRACE)&.prepend("\\")
        end

        def assertion
          out = if @source.skip(/\\A/) then "^"
                elsif @source.skip(/\\[zZ]/) then "$"
                else @source.scan(ASSERTION)
                end
          @asserted = true if out
          out
        end

        def open
          out = @source.skip(/\(\?-mix:/) ? "(?:" : @source.scan(GROUP)
          @groups << LOOKAROUND.match?(out) if out
          out
        end

        # A lookaround takes no quantifier; any other group does.
        def close
          return unless @source.skip(/\)/)

          @asserted = @groups.pop || false
          ")"
        end

        def hex
          if @source.skip(/\\h/) then "[#{HEX}]"
          elsif @source.skip(/\\H/) then "[^#{HEX}]"
          end
        end

        def quantifier = @source.scan(QUANTIFIER)&.sub("{,", "{0,")

        def character_class
          out = @source.scan(/\[\^?+(?!\])/) or return # possessive: `[^]` does not open as `[` with a `^` member
          out << (member || return) until @source.skip(/\]/)
          out << "]"
        end

        def member
          @source.scan(/[^\\\[\]&]+|&(?!&)|\\b/) || @source.scan(ESCAPE) || (HEX if @source.skip(/\\h/)) || escaped("-")
        end

        # An escaped character that is no letter or digit, with its backslash if ECMA-262 has one there.
        def escaped(others)
          char = @source.scan(/\\[^A-Za-z0-9]/m)&.delete_prefix("\\") or return
          SYNTAX_CHARACTERS.include?(char) || others.include?(char) ? "\\#{char}" : char
        end
      end
    end
  end
end

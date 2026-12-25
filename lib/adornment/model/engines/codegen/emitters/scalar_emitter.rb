# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # A number, String, Symbol, boolean, Time or Date, and an `AnyOf` (read by its {AnyOf::Reader}, as if
        # by a coercer): the exact check, with the mode's coercion when it fails, then each constraint.
        # @api private
        class ScalarEmitter < Emitter
          def emit(node, at)
            branches do
              allow_nil(node, at)
              checks(node, at)
              yield if block_given?
            end
          end

          private

          def checks(node, at)
            type_check(node, at)
            kind = Constraints::KINDS.fetch(node[:kind])
            # Before any other check of a String: JSON.parse passes broken UTF-8 through, and lengths, patterns
            # and `in:` must never see it.
            check(at, "!(#{at.var}.ascii_only? || MODEL_TEXT.valid?(#{at.var}))", :string_unicode) if kind.text
            # After the coercion: `Float("1e400")` is Infinity.
            check(at, "!#{at.var}.finite?", :finite_number) if kind.finite
            constraints(node, at)
          end

          def type_check(node, at)
            kind = node[:kind]
            x = at.var
            exact = Conditions.exact(kind, x, trusted: at.trusted?)
            found = coercer(node, at)
            return check(at, "!#{exact}", Messages::TYPE_CODES.fetch(kind)) unless found

            coercer = coercer_ref(node, at, found)
            codes = Messages.type_codes(kind, Coerce.reads_text?(found))
            return check(at, "!#{exact} && MODEL_INVALID.equal?(#{x} = #{coercer}.coerce(#{x}))", codes.first) if codes.one?

            # Which of them depends on the value given, kept in `given` on the coercion path only.
            given = "r#{x}"
            branch("!#{exact} && MODEL_INVALID.equal?(#{x} = #{coercer}.coerce(#{given} = #{x}))") do
              failures = ref(*at.error_key, :types, kind, true) do
                TypeFailures.new(kind, true, node[:format]) { |code, ctx| Error.of(at.own_path, code, ctx) }
              end
              record(under(at, "#{failures}.for(#{given})"), :type)
            end
          end

          # The reference to the type's coercer: one per kind, or per value when it reads the type's own
          # formats or members (another one for JSON, where that makes a difference).
          def coercer_ref(node, at, found)
            key = if at.key? then [:key_coercer, node[:kind], at.trusted?]
                  elsif node[:members] then [:coercer, node[:kind], *at.scope, at.trusted?]
                  elsif node[:format] then [:coercer, node[:kind], *at.scope, :format]
                  else [:coercer, node[:kind]]
                  end
            ref(*key) { found }
          end
        end
      end
    end
  end
end

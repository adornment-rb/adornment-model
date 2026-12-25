# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # What every emitter writes code with. An emitter writes the code of one thing:
        #
        # - a type's (one per type, {Writer::EMITTERS}): `emit(node, at)` writes the checks of a value, each
        #   recording its error, and for a list or a map the loop over what is inside. `node` is the IR type
        #   node, `at` the value's {Place};
        # - {FieldEmitter}, {MethodEmitter} and {ValueMethodEmitter}: what is around a value.
        #
        # The code of a value is one `if` with a branch per check. A valid value takes none of them, or one
        # of the branches after them (a String copied and frozen), or the `else` (a list's or a map's loop).
        #
        # **Where a constant is read.** YJIT (Ruby 3.4 and 4.0) also compiles code that never ran: a class first
        # used when its caller is compiled already, a branch no input took so far. There, a constant right after
        # a value or a local variable (`x.instance_of?(::String)`, `seen += 1` and then `::String === x`) kept
        # the method slow for good, about three times on a small class. So a type is read into a local variable
        # by the first test of it (`(text = ::String) === x && x.instance_of?(text)`), and a count is written
        # after the checks, not before them. spec/late_use_spec.rb tells when it happens again.
        # @api private
        class Emitter
          # How many errors are recorded so far.
          ERROR_COUNT = "errors ? errors.size : 0"

          # @param writer [Writer]
          def initialize(writer)
            @writer = writer
          end

          private

          # --- writing (see {Writer} and {Table}) ---------------------------------------------------

          def line(code) = @writer.line(code)
          def block(head, &) = @writer.block(head, &)
          def branches(&) = @writer.branches(&)
          def branch(test, &) = @writer.branch(test, &)
          def otherwise(&) = @writer.otherwise(&)
          def ref(*key, &) = @writer.table.ref(*key, &)
          def once(*key, &) = @writer.table.once(*key, &)
          def part = @writer.part
          def config = @writer.config

          # Whether undeclared keys are refused. (An application object has none to refuse.)
          def forbid? = config[:extra] == :forbid && !part.attributes?

          # Writes a value's code: its type's emitter does.
          # @yield writes more branches, which a valid value takes (scalar types only)
          def value(node, at, &) = @writer.emit(node, at, &)

          # The same for a value that stays in its local variable: a mutable String becomes its frozen copy.
          def value_in_place(node, at)
            value(node, at) do
              branch("!#{at.var}.frozen?") { line "#{at.var} = #{at.var}.dup.freeze" } if copied?(node, at)
            end
          end

          # --- branches ---------------------------------------------------------------------------

          # The branch of a nil that is allowed. (A field's nil is handled before its checks, by {FieldEmitter}.)
          def allow_nil(node, at)
            branch(null?(at.var)) { line "# nil is allowed" } if nullable?(node) && !at.field?
          end

          # The branch of a failed check, which records the value's error.
          # @param failed [String] the condition
          def check(at, failed, code, ctx = nil)
            branch(failed) { record(error(at, code, ctx), code) }
          end

          # A branch per constraint of the type, in their fixed order.
          def constraints(node, at)
            Conditions::CONSTRAINTS.each do |option, condition|
              next unless node[:constraints].key?(option)

              stored = node[:constraints][option]
              operand = Conditions.literal?(option, stored) ? Literal.emit(stored) : ref(:constraint, *at.scope, option) { stored }
              holds = format(condition, v: at.var, c: operand)
              code, ctx = Messages.constraint(option, stored, node[:shown].fetch(option))
              option == :pattern ? pattern(at, holds, stored, ctx) : check(at, "!(#{holds})", code, ctx)
            end
          end

          # A match past the Regexp's timeout is the value's error, never a raise: the match is nil only
          # then. A rescue clause, not the modifier, so that nothing but the timeout is caught.
          def pattern(at, holds, stored, ctx)
            match = "m#{at.scope.drop(1).join('_')}"
            branch("!(#{match} = begin; #{holds}; rescue ::Regexp::TimeoutError; end)") do
              timeout = error(at, :pattern_timeout, Messages.timeout(stored))
              mismatch = error(at, :string_pattern_mismatch, ctx)
              record("(#{match}.nil? ? #{timeout} : #{mismatch})", :string_pattern_mismatch)
            end
          end

          # --- errors -----------------------------------------------------------------------------

          def record(error, code) = line("(errors ||= []) << #{error} # #{code}")

          # The code of the value's own error: built once, and put under its lists and maps.
          def error(at, code, ctx = nil) = under(at, ref(*at.error_key, code) { Error.of(at.own_path, code, ctx) })

          def under(at, error) = at.levels.empty? ? error : nested(at, error)

          # The code of an error (or a nested class's Failure) put under the field, and under the index at
          # each list and map the value is in:
          #
          #   MODEL_NESTED.new(<path>, i0, MODEL_NESTED.new(<[]>, i0_2, <error>))
          def nested(at, error)
            inside = at.levels.drop(1).reverse.reduce(error) { |inner, index| "MODEL_NESTED.new(#{empty_path}, #{index}, #{inner})" }
            "MODEL_NESTED.new(#{ref(:path, at.field) { at.path }}, #{at.levels.first || 'nil'}, #{inside})"
          end

          def empty_path = ref(:empty_path) { EMPTY_PATH }

          # --- custom validators ------------------------------------------------------------------

          # Runs the validators an item's or a key's type has (`validate:`), when it recorded no error.
          # @param before [String] the local holding the number of errors before its checks
          def custom_validators(node, at, before)
            return if node[:validators].empty?

            validators = ref(at.key? ? :key_validators : :item_validators, at.field, at.depth) { node[:validators] }
            path = at.key? ? ref(:key_path) { Model::Map::KEY_PATH } : empty_path
            given = " && !nil.equal?(#{at.var})" if nullable?(node)
            block("if (#{ERROR_COUNT}) == #{before}#{given}") do
              freeze_text(node, at)
              run_validators(validators, at, under(at, "MODEL_VALIDATORS.at(#{path}, #{at.var})"))
            end
          end

          # A validator never sees the caller's mutable String.
          def freeze_text(node, at)
            line "#{at.var} = #{at.var}.dup.freeze unless #{at.var}.frozen?" if Conditions.freeze?(node[:kind])
          end

          # @param error [String] the code of the error recorded when a validator returned one (none raises)
          def run_validators(validators, at, error)
            line "#{at.var} = MODEL_VALIDATORS.run(self, #{validators}, #{at.var})"
            block("if MODEL_CUSTOM_ERROR === #{at.var}") do
              line "(errors ||= []) << #{error}"
              line "#{at.var} = nil"
            end
          end

          # --- about a type -----------------------------------------------------------------------

          # Whether nil is allowed beside the type. (An `Any`'s nil is a value like any other.)
          def nullable?(node) = node[:nullable] && node[:kind] != :any

          # The code asking whether a value is nil without calling a method of the caller's object: a
          # truthy value is not asked, and a falsy one is nil or false.
          def null?(var) = "(#{var} ? false : #{var}.nil?)"

          def scalar?(node) = !%i[dto list map].include?(node[:kind])

          # Whether a mutable value is stored as a frozen copy. (A dump stores nothing.)
          def copied?(node, at) = Conditions.freeze?(node[:kind]) && !at.dump?

          # What converts a value that is not of the type already, or nil.
          def coercer(node, at)
            return Coerce.for_key(node, config[:mode], at.trusted?) if at.key?

            Coerce.for(node, config[:mode], at.trusted?, casing: part.input_casing)
          end

          # The `ctx` of `depth_exceeded`.
          def depth_ctx = once(:depth_ctx) { { max_depth: config[:max_depth] }.freeze }
        end
      end
    end
  end
end

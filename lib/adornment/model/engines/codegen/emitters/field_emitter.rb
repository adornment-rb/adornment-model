# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # One field of a class: reads its key, says what a missing key or a nil gives, then writes the value's
        # checks (its type's emitter) and the field's custom validators.
        # @api private
        class FieldEmitter < Emitter
          # @param dump [Dump]
          def initialize(writer, dump)
            super(writer)
            @dump = dump
          end

          # @param plan [Plan]
          # @param entry [EntryPoint] the method being written
          def emit(plan, entry)
            # A dump validates the fields it cannot dump directly as `validate` does.
            entry = entry.with(name: part.instance_validator, dump: false) if entry.dump && !@dump.direct?(plan)
            at = Place.field(entry, plan.index, once(:path, plan.index) { [IR.step(plan.field)].freeze })

            line "# #{Comments.field(plan)}"
            line "#{errors_before(plan)} = #{ERROR_COUNT}" if plan.validators # first: no constant may follow it ({Emitter})
            part.attributes? ? attribute(plan, at) : keyed(plan, at)
          end

          private

          # The field read from a Hash by its key.
          def keyed(plan, at)
            key = key_literal(plan)
            line "#{at.var} = input[#{key}]"
            branches do
              if plan.type[:nullable]
                branch(null?(at.var)) { nil_or_missing(plan, at, "input.key?(#{key})") }
              else
                branch("#{null?(at.var)} && !input.key?(#{key})") { line absent_line(plan, at) }
              end
              otherwise { given(plan, at) }
            end
          end

          # The field read from an application object as {Attributes} says; {Unset} when it is not there.
          def attribute(plan, at)
            line "#{at.var} = hash ? input.fetch(:#{plan.name}, unset) : (input.respond_to?(:#{plan.name}) ? input.#{plan.name} : unset)"
            plan.keys.each { |key| line "#{at.var} = input.fetch(\"#{key}\", unset) if hash && unset.equal?(#{at.var})" }
            branches do
              branch("unset.equal?(#{at.var})") { line absent_line(plan, at) || "#{at.var} = nil" }
              branch(null?(at.var)) { plan.validators ? field_validators(plan, at) : line("# nil is allowed") } if plan.type[:nullable]
              otherwise { given(plan, at) }
            end
          end

          # A value: its checks, then its custom validators when they recorded no error.
          def given(plan, at)
            value(plan.type, at)
            if plan.validators
              block("if (#{ERROR_COUNT}) == #{errors_before(plan)}") do
                freeze_text(plan.type, at)
                field_validators(plan, at)
              end
            end
            line "seen += 1" if forbid?
          end

          # A nullable field's nil: a given one is valid, and goes to the custom validators (they see input
          # values, nil included); a missing key gives the default, or its error.
          def nil_or_missing(plan, at, key_given)
            absent = absent_line(plan, at)
            if plan.validators || (forbid? && absent)
              branches do
                branch(key_given) do
                  field_validators(plan, at) if plan.validators
                  line "seen += 1" if forbid?
                end
                otherwise { line absent } if absent
              end
            elsif forbid? then line "seen += 1 if #{key_given}"
            elsif absent then block("unless #{key_given}") { line absent }
            else line "# nil is allowed"
            end
          end

          # @return [String, nil] the line for a missing key: the default (nil for `default: nil`), or the error
          def absent_line(plan, at)
            return "(errors ||= []) << #{error(at, :missing)} # missing" if plan.required?
            return unless plan.default?

            default = ref(:default, plan.index) { plan.default }
            default = "MODEL_FROZEN.copy(#{default}.call)" if plan.factory?
            "#{at.var} = #{@dump.default(plan, default, at)}"
          end

          # The local variable holding how many errors there were before the field's.
          def errors_before(plan) = "b#{plan.index}"

          def field_validators(plan, at)
            validators = ref(:validators, plan.index) { plan.validators }
            run_validators(validators, at, "MODEL_VALIDATORS.at(#{ref(:path, plan.index) { at.path }}, #{at.var})")
          end

          # The field's key as a literal, `"id"` or `:id`: the one value that does not go through the table. The
          # {Compiler} has checked its text (no quote, backslash or `#`). A literal key is one specialized Hash
          # lookup, where `input[MODEL_T[i]]` measured ~20% slower under YJIT.
          def key_literal(plan) = part.style == :string ? "\"#{plan.key}\"" : ":#{plan.name}"
        end
      end
    end
  end
end

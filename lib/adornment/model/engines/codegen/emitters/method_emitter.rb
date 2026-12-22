# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # One generated method of a class: the entry guard, each field, undeclared keys, then the Failure, or
        # the instance (a dump's Hash).
        # @api private
        class MethodEmitter < Emitter
          # @param klass [Class]
          # @param plans [Array<Plan>]
          def initialize(writer, klass, plans)
            super(writer)
            @klass = klass
            @plans = plans
            @dump = Dump.new(writer)
            @fields = FieldEmitter.new(writer, @dump)
          end

          # @param entry [EntryPoint]
          def emit(entry)
            block("def self.#{entry.name}(#{@writer.recursive? ? 'input, depth = 0' : 'input'})") do
              line "return #{own_instance(entry)} if self === input" if part.attributes?
              line "return #{too_deep} if depth > #{Literal.emit(config[:max_depth])} # depth_exceeded" if @writer.recursive?
              part.attributes? ? guard_attributes : guard(entry)
              line "errors = nil"
              line "seen = 0" if forbid?
              @plans.each { |plan| @fields.emit(plan, entry) }
              line "errors = MODEL_EXTRA.forbid(input, #{declared_keys}, errors) if seen != input.size" if forbid?
              # A Failure keeps the input as given, not its plain copy.
              line "return #{failure('errors', entry.trusted || part.attributes? ? 'input' : 'given || input')} if errors"
              entry.dump ? dumped : instance
            end
          end

          private

          # `input[key]` is right only for an exact Hash with no default, no default proc and no identity
          # comparison; any other Hash is read through a plain copy.
          def guard(entry)
            not_a_hash = "return #{refused} unless ::Hash === input"
            return line(not_a_hash) if entry.trusted

            block("unless ::Hash === input && input.instance_of?(::Hash) && ((dflt = input.default) ? false : dflt.nil?) && " \
                  "(input.default_proc ? false : true) && !input.compare_by_identity?") do
              line not_a_hash
              line "given = input"
              line "input = MODEL_INPUT.plain(input)"
            end
          end

          # An application object is anything but plain data ({Attributes.value?}).
          #
          # {Unset} is read into a local variable once: a constant in a branch that first runs after YJIT
          # compiled the method kept that branch slow (a Hash given after objects took three times as long).
          def guard_attributes
            line "unset = MODEL_UNSET"
            line "hash = ::Hash === input"
            line "return #{refused} if !hash && MODEL_ATTRIBUTES.value?(input)"
          end

          # What an instance of the class gives: itself, or what the {Serializer} writes for it.
          def own_instance(entry)
            return "input" unless entry.dump

            part.wire? ? "__model_to_wire_#{part.casing}(input)" : "__model_dump(input)"
          end

          # The Failure of an input that has no fields.
          def refused = failure(ref(:root) { Failure.root(@klass) }, "input")

          def failure(errors, input) = "MODEL_FAILURE.new(#{errors}, #{input}, self, :#{part.input_casing || part.style})"

          def too_deep = ref(:depth) { Failure.new([Error.of([].freeze, :depth_exceeded, depth_ctx)]) }

          def declared_keys = ref(:keys) { Set.new(@plans.map { |plan| part.style == :string ? -plan.key : plan.name }).freeze }

          # Strings are copied once the whole input is valid.
          def instance
            @plans.each { |plan| line "#{plan.var} = #{plan.var}.dup.freeze unless #{plan.var}.frozen?" if Conditions.freeze?(plan.type[:kind]) }
            line "allocate.__model_init(#{@plans.map(&:var).join(', ')})"
          end

          def dumped
            @plans.each { |plan| (conversion = @dump.conversion(plan)) && line(conversion) }
            line @dump.result(@plans, @plans.map { |plan| part.wire? ? "\"#{Casing.key(@klass, plan.field, part.casing)}\" =>" : "#{plan.name}:" })
          end
        end
      end
    end
  end
end

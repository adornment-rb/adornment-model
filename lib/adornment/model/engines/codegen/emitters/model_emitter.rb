# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # A value of a nested model class: the class's own generated method validates it, and its Failure is
        # kept as one node of this class's errors.
        # @api private
        class ModelEmitter < Emitter
          def emit(node, at)
            return instance_or_call(node, at) if at.field? || !node[:nullable]

            block("unless #{null?(at.var)}") { instance_or_call(node, at) }
          end

          private

          # In Ruby input, an instance of the class passes as it is; a dump dumps it. (JSON has none, and what
          # reads attributes takes an instance itself.)
          def instance_or_call(node, at)
            klass = ref(:class, at.field) { node[:class] }
            if at.trusted? || part.attributes? then call(node, at, klass)
            elsif at.dump?
              branches do
                branch("#{klass} === #{at.var}") { line "#{at.var} = #{klass}.#{dump_method}(#{at.var})" }
                otherwise { call(node, at, klass) }
              end
            else
              block("unless #{klass} === #{at.var}") { call(node, at, klass) }
            end
          end

          # Between two classes of a recursive cycle, the depth goes one down.
          def call(node, at, klass)
            depth = ", depth + 1" if @writer.recursive? && IR.recursive?(node[:class])
            line "#{at.var} = #{klass}.#{at.entry.name}(#{at.var}#{depth})"
            failed = "#{at.var}.instance_of?(MODEL_FAILURE)"
            failure = "(errors ||= []) << #{nested(at, at.var)}"
            return line("#{failure} if #{failed}") unless at.field?

            block("if #{failed}") do
              line failure
              line "#{at.var} = nil"
            end
          end

          # The method that dumps an instance: `to_h`'s, or the casing's `to_wire`.
          def dump_method = part.wire? ? "__model_to_wire_#{part.casing}" : "__model_dump"
        end
      end
    end
  end
end

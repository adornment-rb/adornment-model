# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # An `Any`: no type check; the value becomes its frozen copy ({Frozen}), which fails only for a value
        # nested deeper than `max_depth:`.
        # @api private
        class AnyEmitter < ScalarEmitter
          private

          def checks(_node, at)
            copy = "MODEL_FROZEN.copy(#{at.var}, #{Literal.emit(config[:max_depth])})"
            check(at, "MODEL_FROZEN::TOO_DEEP.equal?(#{at.var} = #{copy})", :depth_exceeded, depth_ctx)
          end
        end
      end
    end
  end
end

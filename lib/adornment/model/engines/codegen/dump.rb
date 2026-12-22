# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # How a dump part (`validate_to_h`, or a casing's `validate_to_wire`) gives each field as `to_h` (or
        # `to_wire`) would, without building an instance.
        #
        # Most fields are dumped directly: their checks leave the dumped value in the local variable. The
        # others are validated as `validate` does, then written by the {Serializer} ({#conversion}).
        # @api private
        class Dump
          # @param writer [Writer]
          def initialize(writer)
            @part = writer.part
            @table = writer.table
          end

          # Whether the field's checks dump it. Not with an `Any` or an `AnyOf` in it (dumped by their own
          # rules), nor when a custom validator sees a list, a map or a nested value: it must get the frozen
          # copy or the instance that `validate` would give it.
          def direct?(plan)
            types = types(plan.type)
            return false if types.any? { |node| %i[any any_of].include?(node[:kind]) }

            seen = types.reject { |node| node[:validators].empty? }
            seen << plan.type if plan.validators
            seen.none? { |node| %i[dto list map].include?(node[:kind]) }
          end

          # @return [String, nil] the line that writes a valid field: one that is not dumped directly and, in a
          #   casing, one with a map, whose keys are written in the casing
          def conversion(plan)
            return if direct?(plan) && !(@part.wire? && inside?(plan, :map))

            "#{plan.var} = #{written(plan, plan.var)}"
          end

          # The code of a field's default as the dump gives it.
          # @param code [String] the default's
          # @param at [Place]
          def default(plan, code, at) = converts_default?(plan, at) ? written(plan, code) : code

          # The code of the dumped Hash, without the fields left {Unset}.
          # @param keys [Array<String>] the code of each field's key
          def result(plans, keys)
            hash = "{ #{plans.zip(keys).map { |plan, key| "#{key} #{plan.var}" }.join(', ')} }"
            plans.any? { |plan| Unset.equal?(plan.field[:default]) } ? "#{serializer_ref}.given(#{hash})" : hash
          end

          private

          # A casing writes every default (a map's keys too; twice does no harm). `to_h` changes a default that
          # may hold an instance; a field that is not dumped directly is converted later.
          def converts_default?(plan, at)
            return true if @part.wire?
            return false unless at.dump?

            plan.factory? ? inside?(plan, :dto) : !serializer.value(plan.type, plan.default).eql?(plan.default)
          end

          def written(plan, code) = "#{serializer_ref}.value(#{@table.ref(:type, plan.index) { plan.type }}, #{code})"
          def serializer_ref = @table.ref(:serializer) { serializer }
          def serializer = @part.wire? ? Serializer::TO_WIRE.fetch(@part.casing) : Serializer::TO_H

          def inside?(plan, kind) = types(plan.type).any? { |node| node[:kind] == kind }

          # A type, and the types inside: a list's items and a map's values, not a nested class's fields.
          # (A map's keys are scalars.)
          def types(node)
            inside = node[:item] || node[:value]
            inside ? [node, *types(inside)] : [node]
          end
        end
      end
    end
  end
end

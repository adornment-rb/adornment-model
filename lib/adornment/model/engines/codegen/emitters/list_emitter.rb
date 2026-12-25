# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # A list: the Array check and its size, before any item is looked at, then one loop over the items,
        # each written by its own type's emitter.
        # @api private
        class ListEmitter < Emitter
          def emit(node, at)
            line "#{at.var} = MODEL_ATTRIBUTES.list(#{at.var}) unless ::Array === #{at.var}" if part.attributes?
            branches do
              allow_nil(node, at)
              check(at, "!(#{at.trusted? ? '::Array' : '(array = ::Array)'} === #{at.var})", :list_type)
              constraints(node, at)
              otherwise do
                # JSON.parse returns exact Arrays. In Ruby input, a subclass is copied before its `[]` runs.
                line "#{at.var} = array.new(#{at.var}) unless #{at.var}.instance_of?(array)" unless at.trusted?
                node[:item][:kind] == :dto ? instances(node[:item], at) : values(node[:item], at)
              end
            end
          end

          private

          # Items of a model class: a new Array of the instances.
          def instances(node, list)
            out = list.local("o")
            line "#{out} = ::Array.new(#{list.var}.size)"
            each_item(node, list) do |item, index|
              validated_item(node, item, list)
              line "#{out}[#{index}] = #{item.var}"
            end
            line "#{list.var} = #{out}#{'.freeze' unless list.dump?}"
          end

          # Any other items: the caller's Array when no item changed (and it is frozen, unless this is a
          # dump, which stores nothing), else a copy, made for the first item that changed.
          def values(node, list)
            out = list.local("o")
            line "#{out} = nil"
            each_item(node, list) do |item, index|
              given = "#{list.var}[#{index}]"
              copy = "(#{out} ||= #{list.var}.dup)[#{index}]"
              if scalar?(node) && node[:validators].empty?
                value(node, item) { store_changed(node, item, given, copy) }
              else
                validated_item(node, item, list)
                line "#{copy} = #{item.var} unless #{item.var}.equal?(#{given})"
              end
            end
            unchanged = "#{list.var}.frozen? ? #{list.var} : #{list.var}.dup.freeze"
            line list.dump? ? "#{list.var} = #{out} if #{out}" : "#{list.var} = #{out} ? #{out}.freeze : (#{unchanged})"
          end

          # A valid scalar item's branches: it is stored when it is a mutable String, or was converted.
          def store_changed(node, item, given, copy)
            branch("!#{item.var}.frozen?") { line "#{copy} = #{item.var}.dup.freeze" } if copied?(node, item)
            branch("!#{item.var}.equal?(#{given})") { line "#{copy} = #{item.var}" } if node[:kind] == :any || coercer(node, item)
          end

          def each_item(node, list)
            index, size = list.locals("i", "n")
            item = list.item(index)
            line "#{index} = 0"
            line "#{size} = #{list.var}.size"
            block("while #{index} < #{size}") do
              line "#{list.local('e')} = #{ERROR_COUNT}" unless node[:validators].empty? # first: no constant may follow it ({Emitter})
              line "#{item.var} = #{list.var}[#{index}]"
              yield item, index
              line "#{index} += 1"
            end
          end

          # An item, then its own custom validators.
          def validated_item(node, item, list)
            value(node, item)
            custom_validators(node, item, list.local("e"))
          end
        end
      end
    end
  end
end

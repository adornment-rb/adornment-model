# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Rules
        # The Ruby condition that recognizes a valid value without its {Rule}. A value that does not meet it
        # goes to the rule, valid or not: the condition may be too strict, never too loose.
        #
        #   Integer, gt: 0          ::Integer === v && v > 0
        #   List[Integer]           v.instance_of?(::Array) && (i = 0; i += 1 while ::Integer === v[i]; i == v.size)
        #   Address                 ::Hash === v && !(MODEL_FAILURE === (v = <Address>.__model_validate_str(v)) && (v = R.refused(v)))
        #
        # A model class reads its value in place: `v` becomes the instance, or a {Rejected} its rule (R) then
        # returns as it is. Finite numbers are printed; any other bound is asked of the rule. A type
        # with a pattern has no condition: a hostile text must not use up its timeout here and again in the
        # rule. (A field's pattern has a branch of its own: {Compiler#pattern}.)
        class FastCheck
          TEXT = "(text = ::String) === %<v>s && %<v>s.instance_of?(text) && (%<v>s.ascii_only? || MODEL_TEXT.valid?(%<v>s))"
          EXACT = {
            integer: "::Integer === %<v>s",
            float: "::Float === %<v>s && %<v>s.finite?",
            string: TEXT,
            symbol: "::Symbol === %<v>s",
            boolean: "(true.equal?(%<v>s) || false.equal?(%<v>s))",
            dto: "::Hash === %<v>s",
            list: "(array = ::Array) === %<v>s && %<v>s.instance_of?(array)",
            map: "(exact = ::Hash) === %<v>s && %<v>s.instance_of?(exact) && !%<v>s.compare_by_identity?"
          }.freeze
          BOUNDS = { gt: "%<v>s > %<bound>s", ge: "%<v>s >= %<bound>s", lt: "%<v>s < %<bound>s", le: "%<v>s <= %<bound>s",
                     min_length: "%<v>s.length >= %<bound>s", max_length: "%<v>s.length <= %<bound>s",
                     min_items: "%<v>s.size >= %<bound>s", max_items: "%<v>s.size <= %<bound>s",
                     min_entries: "%<v>s.size >= %<bound>s", max_entries: "%<v>s.size <= %<bound>s",
                     in: "%<rule>s.one_of?(%<v>s)" }.freeze

          # @param context [Context]
          def initialize(context)
            @context = context
          end

          # @param type [Hash] an IR type node
          # @param var [String] the local variable holding the value
          # @param rule [String] the code of the value's rule
          # @return [String, nil] nil when the rule must see every value of the type
          def of(type, var, rule)
            # An application object may be of any class: the model class's own method refuses what has no fields.
            exact = @context.entry.attributes && type[:kind] == :dto ? "!nil.equal?(%<v>s)" : EXACT[type[:kind]]
            return if !exact || !type[:validators].empty? || type[:constraints].key?(:pattern)

            inside = inside(type, var, rule) or return
            [format(exact, v: var), *bounds(type, var, rule), *inside].join(" && ")
          end

          # @return [String] what a class stores of a value that met the condition: a String, a list and a map are
          #   still the caller's, so a frozen copy unless they are frozen (`var` itself when there is nothing to copy)
          def self.stored(type, var)
            frozen = "(#{var}.frozen? ? #{var} : #{var}.dup.freeze)"
            case type[:kind]
            when :string then frozen
            when :list
              case type[:item][:kind]
              when :dto then var
              when :string then "MODEL_RULES.frozen_list(#{var})"
              else frozen
              end
            when :map then "MODEL_RULES.frozen_map(#{var})"
            else var
            end
          end

          private

          def bounds(type, var, rule)
            type[:constraints].map do |option, bound|
              format(BOUNDS.fetch(option), v: var, rule: rule, bound: (Codegen::Literal.emit(bound) if ::Numeric === bound))
            end
          end

          # The conditions on what is in the value, or nil when it has parts that only their rules can check.
          def inside(type, var, rule)
            case type[:kind]
            when :dto then ["!(MODEL_FAILURE === (#{var} = #{rule}.klass.#{@context.entry.name}(#{var}#{depth(type)})) && (#{var} = #{rule}.refused(#{var})))"]
            when :list then items(type[:item], var, rule)
            when :map then entries(type, var, rule)
            else []
            end
          end

          def items(item, var, rule)
            return unless item[:validators].empty?
            if item[:kind] == :dto
              return if item[:nullable]

              return ["!(MODEL_REJECTED === (#{var} = #{rule}.item.klass.#{ModelList.name(@context.entry)}(#{var}, #{rule}.path#{depth(item)})))"]
            end

            check = scalar(item, "x", "#{rule}.item") or return
            # Stops at the first item that is not valid, or past the end: there `x` is nil, which no check accepts,
            # and an item that may be nil has an index.
            check = "nil.equal?(x) ? i < #{var}.size : #{check}" if item[:nullable]
            ["(i = 0; i += 1 while (x = #{var}[i]; #{check}); i == #{var}.size)"]
          end

          def entries(type, var, rule)
            return if type[:value][:nullable] || @context.entry.casing

            key = scalar(type[:key], "k", "#{rule}.key")
            value = scalar(type[:value], "x", "#{rule}.value")
            ["#{var}.each_pair { |k, x| break unless #{key} && #{value} }"] if key && value
          end

          def scalar(type, var, rule) = (of(type, var, rule) unless %i[dto list map].include?(type[:kind]))

          def depth(type) = (", depth + 1" if @context.deeper?(type[:class]))
        end
      end
    end
  end
end

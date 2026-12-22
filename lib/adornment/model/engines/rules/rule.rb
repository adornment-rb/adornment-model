# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Rules
        # What a rule returns for a value it refuses: its error node. Nothing outside this engine makes one,
        # so no input value, default or validator result can be mistaken for one.
        class Rejected
          def initialize(node)
            @node = node
            freeze
          end

          # @param errors [Array, nil] the errors so far
          # @return [Array] with this value's
          def add_to(errors) = (errors || []) << @node

          # The same, put under a list or a map and the index.
          def add_under(path, index, errors) = (errors || []) << Nested.new(path, index, @node)
        end

        # The same for a list or a map: the nodes of its refused items.
        class RejectedItems < Rejected
          def add_to(errors) = errors ? errors.concat(@node) : @node

          def add_under(path, index, errors)
            @node.each { |node| (errors ||= []) << Nested.new(path, index, node) }
            errors
          end
        end

        # What the rules of one generated method have in common: the class, the method ({Entry}) and the
        # errors made so far.
        Context = Data.define(:klass, :config, :recursive, :entry, :rejections) do
          def initialize(rejections: {}, **) = super

          # @return [Rejected] the same object for the same error
          def rejected(path, code, ctx = nil) = rejections[[path, code, ctx]] ||= Rejected.new(Error.of(path, code, ctx))

          def dump? = entry.dump?
          def deeper?(nested) = recursive && IR.recursive?(nested)
        end

        # Checks, converts, and accepts or refuses a value: one class per type, one object per place the type is used.
        class Rule
          # @param node [Hash] an IR type node
          # @param path [Array<Symbol>] the path of the value's own errors: a field's, or `[]` for a value
          #   inside a list or a map, which puts it under itself
          # @param context [Context]
          def self.build(node, path, context, coercer: Coerce.for(node, context.config[:mode], context.entry.json, casing: context.entry.casing))
            rule = BY_KIND.fetch(node[:kind]).new(node, path, context, coercer)
            node[:validators].empty? ? rule : Validated.new(rule, node[:validators], path, context, skip_nil: rule.nullable?)
          end

          def initialize(node, path, context, coercer)
            @path = path
            @nullable = node[:nullable]
            @coercer = coercer
            if Messages::TYPE_CODES.key?(node[:kind])
              @type_errors = TypeFailures.new(node[:kind], !coercer.nil?, node[:format]) { |code, ctx| context.rejected(path, code, ctx) }
            end
            @errors = node[:constraints].to_h do |option, bound|
              [option, context.rejected(path, *Messages.constraint(option, bound, node[:shown].fetch(option)))]
            end
          end

          attr_reader :path

          def nullable? = @nullable

          # @param value [Object] the value as given
          # @param depth [Integer] how many classes of a recursive cycle are around it
          # @return [Object] the value as it is stored, or a {Rejected}
          def apply(value, depth) = raise(NotImplementedError)

          # Without its custom validators.
          def unvalidated = self
        end

        # A rule, then the custom validators of its place (`validate:`, `Validates`).
        class Validated
          attr_reader :unvalidated

          # @param skip_nil [Boolean] a list's or a map's allowed nil is not validated; a field's is
          def initialize(rule, names, path, context, skip_nil: false)
            @unvalidated = rule
            @names = names
            @path = path
            @owner = context.klass
            @skip_nil = skip_nil
            freeze
          end

          def nullable? = @unvalidated.nullable?

          def apply(value, depth)
            value = @unvalidated.apply(value, depth)
            return value if Rejected === value || (@skip_nil && nil.equal?(value))

            # A validator never sees the caller's mutable text.
            value = value.dup.freeze if (::String === value || Temporal.value?(value)) && !value.frozen?
            result = Validators.run(@owner, @names, value)
            CustomError === result ? Rejected.new(Validators.at(@path, result)) : result
          end
        end

        # A rule whose value {Serializer} writes afterwards: what `to_h` or `to_wire` would give.
        class Dumped
          # (A casing writes a map's keys too.)
          def self.needed?(field, entry)
            !Fields.direct?(field) || (entry.wire? && IR.nodes(field[:type]).any? { |node| node[:kind] == :map })
          end

          def initialize(rule, node, serializer)
            @rule = rule
            @node = node
            @serializer = serializer
            freeze
          end

          def apply(value, depth)
            value = @rule.apply(value, depth)
            Rejected === value ? value : @serializer.value(@node, value)
          end
        end
      end
    end
  end
end

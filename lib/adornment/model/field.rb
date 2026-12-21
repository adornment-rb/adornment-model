# frozen_string_literal: true

require "did_you_mean"

module Adornment
  module Model
    # `Field(type, default:, **constraints)` above one `attr_reader` declares a field.
    # The type, the options and the constraints are checked here, at the `Field(...)` line, and
    # every error names that line; the reader is checked when it is defined ({Attach}).
    #
    # - Nullability is the type's: `Optional[T]` ({Optional}) takes `nil`, at any level, and so
    #   does {Any}.
    # - `default: value`: what a missing key gives; without one the key is required, whatever the
    #   type. A literal must pass the type's exact check and its constraints at every level (`nil`
    #   only where `Optional` or `Any` allows it); it is deep-frozen once and shared.
    # - `default: -> { ... }`: a factory, called only for a missing key; its result is deep-frozen
    #   ({Frozen.copy}) and not checked.
    #
    # - `default: Unset`: a missing key is told apart from a nil one ({Unset}).
    # - `key: "services.id"`: the field's name outside Ruby ({Config#names} sets it for a whole class).
    #
    # A default never replaces an explicit `nil`: that is a type error unless the type is `Optional`.
    #
    # Types: Integer, Float, String, Symbol, {Boolean}, Time, Date ({Temporal}; `format:` names the
    # text they accept), {Any} (every value), Model classes
    # (nested), and lists of any of them, lists included ({List}). Keyword arguments constrain the
    # type immediately to their left: `Field`'s constrain the field's type, `List[...]`'s its
    # items. Which constraints a kind takes: {Constraints::KINDS}; nested classes and Any take none.
    class Field
      include Adornment::Annotation[targets: [:instance]]

      # The value of `default:` when none is given (no ivar is set for it).
      NONE = Object.new.freeze

      # @return [Class, Module, List::Type]
      attr_reader :type
      # @return [Hash{Symbol => Object}] the constraints of the field's type, as declared
      #   (deep-frozen by core)
      attr_reader :constraints
      # Field => "path:line" of its `Field(...)` (frozen), for definition-time warnings. Held from
      # the declaration until the field attaches to its reader ({#validate}), which moves it to
      # the declaring class, so it lives as long as the class (a WeakMap would drop the String
      # at the next GC: its values are weak too). Keyed by identity, outside the ivars: an
      # annotation's ivars are its value (`==`, `hash`, `inspect`), and two equal declarations on
      # different lines must stay equal. A declaration that never attaches keeps its entry.
      DECLARED_AT = {}.compare_by_identity
      # The frames between the user's `Field(...)` and `initialize`: this gem's (not its shipped
      # conformance suite, lib/adornment/model/rspec/, whose fields are declarations too),
      # adornment-core's and Ruby's own.
      OWN_FRAMES = %r{/lib/adornment/(?:core|model)(?:/(?!rspec/)|\.rb\z)|\A<internal:}
      # The user's frame, counted from {#initialize}, for a declaration through core's `Field(...)`
      # method (core's `new`, twice, then the declaration method): one frame read, not a scan.
      # Any other path (`Field.new` called directly, another core) falls back to a scan of
      # {SCAN} frames for the first that is not {OWN_FRAMES}.
      DECLARATION_FRAME = 4
      SCAN = 16

      # Keywords that are not constraints: where they go, when given in the wrong place.
      NOT_CONSTRAINTS = %i[default validate format key].freeze
      # What `key:` may be: it is printed into generated source between quotes.
      KEY = /\A[A-Za-z0-9_](?:[A-Za-z0-9_.-]*[A-Za-z0-9_])?\z/

      # @param owner [Class] the class that declares the field
      # @param name [Symbol]
      # @return [String, nil] "path:line" of the field's `Field(...)`, when known
      def self.location(owner, name) = owner.instance_variable_get(:@__model_locations)&.[](name)

      # The frames {#initialize} skips to find the declaration: {OWN_FRAMES}, and in a subclass
      # built elsewhere (adornment-api's parameters, `Query[...]`) the frames of its own construction.
      # @return [Regexp]
      def self.own_frames = OWN_FRAMES

      # Whether instances attach to a reader, and so keep their location until they do ({#validate}).
      # A subclass whose instances are held elsewhere (adornment-api's parameters, inside `Params`)
      # answers false: its errors still name the declaration line, but nothing is kept.
      def self.attaches? = true

      # @param type [Class, Module, List::Type] a type, or `List[item, **item_constraints]`
      # @param default [Object, Proc] a literal, or a zero-argument factory
      # @param key [String, nil] the field's name in String-keyed input, JSON and JSON Schema
      # @param constraints [Hash{Symbol => Object}] the type's constraints
      # @raise [DefinitionError] naming the `Field(...)` line: for an unsupported type, a keyword
      #   that does not apply to its type or is unknown, or a value of the wrong kind
      def initialize(type, default: NONE, key: nil, **constraints)
        declared_at = caller_locations(DECLARATION_FRAME, 1).first
        own = self.class.own_frames
        if declared_at.nil? || own.match?(declared_at.path) || !own.match?(caller_locations(DECLARATION_FRAME - 1, 1).first.path)
          declared_at = caller_locations(1, SCAN).find { |frame| !own.match?(frame.path) }
        end
        location = "#{declared_at.path}:#{declared_at.lineno}".freeze if declared_at
        begin
          raise DefinitionError, "optional: is gone: use Optional[T] (and default: nil to make it omittable)" if constraints.key?(:optional)
          raise DefinitionError, Field.misplaced_validate(type) if constraints.key?(:validate)

          raise DefinitionError, "key: must be a String of letters, digits, _, - and ., got #{key.inspect}" unless key.nil? || (key.is_a?(String) && KEY.match?(key))

          node = Field.node(type, constraints, [])
          Field.check_default(node, default) unless default.equal?(NONE)
        rescue DefinitionError => e
          raise DefinitionError, location ? "#{location}: #{e.message}" : e.message
        end
        @type = type
        @default = default unless default.equal?(NONE)
        @key = key.dup.freeze if key
        @constraints = constraints
        DECLARED_AT[self] = location if location && self.class.attaches?
      end

      # @return [Boolean] whether `default:` was given
      def default? = instance_variable_defined?(:@default)

      # @return [Object, Proc, nil] the default (deep-frozen by core), or nil without one
      def default = @default

      # @return [String, nil] the field's own name outside Ruby
      def key = @key

      # @return [Boolean] whether the default is a factory
      def factory? = @default.is_a?(Proc)

      # @return [Boolean] whether a missing key is an error
      def required? = !default?

      # @return [Boolean] whether the value may be nil (the type is `Optional[...]`)
      def nullable? = node[:nullable]

      # @return [Boolean] whether the field is a list
      def list? = @type.is_a?(List::Type)

      # The field's type as a tree, as declared: `{ kind:, type:, nullable:, constraints:,
      # validators: }`, `class:` for a nested class, `item:` for a list. The {IR} normalizes it.
      # @return [Hash]
      def node = Field.node(@type, @constraints, [])

      # Core's attachment check: see {Attach.check!}.
      # @param site [Adornment::Core::Site]
      def validate(site)
        Attach.check!(site)
        move_location(site.owner, site.name)
      end

      # Moves the declaration's location (see {DECLARED_AT}) to the class the field is now part
      # of, under its name.
      # @api private
      # @return [void]
      def move_location(owner, name)
        location = DECLARED_AT.delete(self) or return
        (owner.instance_variable_get(:@__model_locations) || owner.instance_variable_set(:@__model_locations, {}))[name] = location
      end

      class << self
        # One type of the tree, checked, with the constraints and validators that apply to it.
        # @param type [Object] as written
        # @param constraints [Hash] the keywords to its right
        # @param validators [Array<Symbol>] `validate:` (items only)
        # @return [Hash] see {#node}
        # @raise [DefinitionError]
        def node(type, constraints, validators)
          return optional_node(type, constraints, validators) if type.is_a?(Optional::Type)
          return list_node(type, constraints, validators) if type.is_a?(List::Type)
          return any_of_node(type, constraints, validators) if type.is_a?(AnyOf::Type)
          return map_node(type, constraints, validators) if type.is_a?(Map::Type)
          raise DefinitionError, "#{type.inspect} goes only in Map's key position: Map[#{type.inspect}, ...]" if type.is_a?(Key::Type)

          kind = kind(type)
          raise DefinitionError, "Any has no constraints, got #{constraints.keys.map { |option| "#{option}:" }.join(', ')}" if kind == :any && !constraints.empty?

          temporal = Temporal::KINDS.include?(kind)
          if temporal
            formats = Temporal.formats(kind, constraints[:format])
            constraints = constraints.except(:format)
          end
          constraints.each { |option, value| check_constraint(type, kind, option, value) }
          # Any takes nil like any other value.
          node = { kind: kind, type: type, nullable: kind == :any, constraints: constraints, validators: validators }
          node[:class] = type if kind == :dto
          node[:format] = formats if temporal
          node
        end

        # @return [Symbol] the value kind of a type that is not a list (see {Constraints::KINDS})
        # @raise [DefinitionError] for anything else
        def kind(type)
          return :dto if type.is_a?(Class) && type < InstanceMethods

          if type.is_a?(Array)
            raise DefinitionError, "#{type.inspect} is not a type: write a list as List[#{type.map(&:inspect).join(', ')}]"
          end
          # `Hash[String, Integer]` is Ruby's Hash.[], which built `{String => Integer}`.
          raise DefinitionError, "#{type.inspect} is not a type: write a map as Map[K, V] (Hash[...] builds a Hash)" if type.is_a?(Hash)
          unless type.is_a?(Module)
            raise DefinitionError, "#{type.inspect} is not a type; write Adornment::Model::List[...], Adornment::Model::Optional[...], " \
                                   "Adornment::Model::Map[...] or Adornment::Model::Any (a constant of that name in this namespace shadows it)"
          end

          Constraints::SCALARS.fetch(type) do
            short = Module.instance_method(:name).bind_call(type)&.split("::")&.last
            if short == "Any"
              raise DefinitionError, "#{type.inspect} is not Adornment::Model::Any; for any value, write Adornment::Model::Any " \
                                     "(#{type.inspect} shadows Any in this namespace)"
            end
            if %w[Map Key].include?(short)
              raise DefinitionError, "#{type.inspect} is not Adornment::Model::#{short}; write Adornment::Model::#{short}[...] " \
                                     "(#{type.inspect} shadows #{short} in this namespace)"
            end
            supported = "#{Constraints::SCALARS.keys.map(&:inspect).join(', ')}, Model classes, List[...], Map[...]"
            raise DefinitionError, "unsupported field type #{type.inspect}; supported: #{supported}"
          end
        end

        # A literal default (or nil, or a factory) checked against the whole type tree.
        # @return [void]
        # @raise [DefinitionError]
        def check_default(node, default)
          return if Unset.equal?(default)

          if default.is_a?(Proc)
            return if default.arity.zero?

            raise DefinitionError, "default: a factory takes no arguments, this one takes #{default.arity}"
          end
          if default.nil?
            return if node[:nullable]

            raise DefinitionError, "default: nil requires Optional[...]: #{node[:type].inspect} is not nullable"
          end
          return if node[:kind] == :any
          return check_list_default(node, default) if node[:kind] == :list
          return check_map_default(node, default) if node[:kind] == :map
          return check_scalar_default(node, default) unless node[:kind] == :dto
          return if default.instance_of?(node[:class])

          raise DefinitionError, "default: must be a #{node[:class].inspect} instance, got #{default.inspect}"
        end

        # The `validate:` keyword given to Field.
        def misplaced_validate(type)
          where = if type.is_a?(List::Type) then "inside List[...] (for each item)"
                  elsif type.is_a?(Map::Type) then "inside Map[...] (for each value) or Key[...] (for each key)"
                  else "only inside List[...] or Map[...] (for each item, value or key)"
                  end
          "validate: goes #{where}; for the whole field, write Validates(:name) above a validator method"
        end

        private

        def list_node(type, constraints, validators)
          raise DefinitionError, "List needs one item type: List[String]" if type.item.equal?(List::NONE)
          unless type.extra.empty?
            raise DefinitionError, "List takes one item type, got #{[type.item, *type.extra].map(&:inspect).join(', ')}"
          end

          options = type.options
          raise DefinitionError, "#{type.inspect}: default: belongs to Field" if options.key?(:default)
          raise DefinitionError, "#{type.inspect}: optional: is gone: write List[Optional[T]] for items that may be nil" if options.key?(:optional)

          item = node(type.item, options.except(:validate), (options.key?(:validate) ? item_validators(type, options[:validate]) : [].freeze))
          constraints.each { |option, value| check_list_constraint(type, item, option, value) }
          if constraints.key?(:min_items) && constraints.key?(:max_items) && constraints[:min_items] > constraints[:max_items]
            raise DefinitionError, "min_items: #{constraints[:min_items]} is greater than max_items: #{constraints[:max_items]}"
          end

          { kind: :list, type: type, nullable: false, constraints: constraints, validators: validators, item: item }
        end

        # `AnyOf[String, Integer]`: each member is checked as a type of its own.
        def any_of_node(type, constraints, validators)
          raise DefinitionError, "AnyOf needs at least two types: AnyOf[String, Integer]" if type.members.size < 2
          raise DefinitionError, "#{type.inspect} takes no keywords; `in:` goes on the Field" unless type.options.empty?

          type.members.each do |member|
            if member.is_a?(Optional::Type) || member.is_a?(AnyOf::Type) || member.equal?(Any)
              raise DefinitionError, "#{type.inspect}: #{member.inspect} cannot be a member; write Optional[AnyOf[...]] for nil"
            end
            node(member, {}, [])
          end
          constraints.each { |option, value| check_constraint(type, :any_of, option, value) }
          { kind: :any_of, type: type, nullable: false, constraints: constraints, validators: validators, members: type.members }
        end

        # `Map[K, V, **value_constraints]`: the keywords constrain V (`validate:` its values); the
        # map's own `min_entries:` / `max_entries:` come from where it is used.
        def map_node(type, constraints, validators)
          if type.key.equal?(Map::NONE) || type.value.equal?(Map::NONE)
            raise DefinitionError, "Map needs a key type and a value type: Map[String, Integer]"
          end
          unless type.extra.empty?
            raise DefinitionError, "Map takes a key type and a value type, got #{[type.key, type.value, *type.extra].map(&:inspect).join(', ')}"
          end

          options = type.options
          raise DefinitionError, "#{type.inspect}: default: belongs to Field" if options.key?(:default)

          key = key_node(type.key)
          value = node(type.value, options.except(:validate), (options.key?(:validate) ? item_validators(type, options[:validate]) : [].freeze))
          constraints.each { |option, given| check_map_constraint(type, value, option, given) }
          if constraints.key?(:min_entries) && constraints.key?(:max_entries) && constraints[:min_entries] > constraints[:max_entries]
            raise DefinitionError, "min_entries: #{constraints[:min_entries]} is greater than max_entries: #{constraints[:max_entries]}"
          end

          { kind: :map, type: type, nullable: false, constraints: constraints, validators: validators, key: key, value: value }
        end

        # A map's key: String, Symbol or Integer, never nil; `Key[T, **constraints]` constrains it
        # (`validate:` its keys).
        def key_node(type)
          options = {}
          if type.is_a?(Key::Type)
            raise DefinitionError, "Key needs one type: Key[String]" if type.item.equal?(Key::NONE)
            raise DefinitionError, "Key takes one type, got #{[type.item, *type.extra].map(&:inspect).join(', ')}" unless type.extra.empty?

            written = type
            options = type.options
            type = type.item
          end
          if type.is_a?(Optional::Type)
            raise DefinitionError, "Map keys are never nil: #{(written || type).inspect} cannot take Optional[...]"
          end

          kind = (Constraints::SCALARS[type] if type.is_a?(Module))
          unless %i[string symbol integer].include?(kind)
            raise DefinitionError, "Map keys must be String, Symbol or Integer, got #{type.inspect}"
          end

          node(type, options.except(:validate), (options.key?(:validate) ? item_validators(written, options[:validate]) : [].freeze))
        end

        # `Optional[T]`: T's node, nullable. Transparent to keywords: they constrain T.
        def optional_node(type, constraints, validators)
          raise DefinitionError, "Optional needs one type: Optional[String]" if type.item.equal?(Optional::NONE)
          unless type.extra.empty?
            raise DefinitionError, "Optional takes one type, got #{[type.item, *type.extra].map(&:inspect).join(', ')}"
          end
          unless type.options.empty?
            raise DefinitionError, "#{type.inspect}: Optional takes no keywords; they belong to the enclosing position " \
                                   "(Field Optional[String], min_length: 1 or List[Optional[String], min_length: 1])"
          end
          raise DefinitionError, "#{type.inspect}: Optional[Optional[...]] is redundant" if type.item.is_a?(Optional::Type)
          raise DefinitionError, "#{type.inspect} is redundant: Any already accepts nil" if type.item.equal?(Any)

          node(type.item, constraints, validators).merge(nullable: true, type: type)
        end

        def item_validators(type, value)
          names = value.is_a?(Array) ? value : [value]
          unless !names.empty? && names.all?(Symbol)
            raise DefinitionError, "#{type.inspect}: validate: takes a method name or a list of them, got #{value.inspect}"
          end

          names.uniq.freeze
        end

        # A list's own constraint (`min_items:`, `max_items:`), or a keyword that belongs elsewhere.
        def check_list_constraint(type, item, option, value)
          return check_constraint(type, :list, option, value) if Constraints::KINDS.fetch(:list).options.include?(option)
          return check_constraint(type, :list, option, value) unless Constraints::KINDS.fetch(item[:kind]).options.include?(option) || item_format?(item, option)

          moved = List::Type.new(item: type.item, extra: [], options: type.options.merge(option => value))
          raise DefinitionError, "#{option}: applies to the items, not the list; did you mean #{moved.inspect}?"
        end

        # A map's own constraint (`min_entries:`, `max_entries:`), or a keyword that belongs elsewhere.
        def check_map_constraint(type, value, option, given)
          return check_constraint(type, :map, option, given) if Constraints::KINDS.fetch(:map).options.include?(option)
          return check_constraint(type, :map, option, given) unless Constraints::KINDS.fetch(value[:kind]).options.include?(option) || item_format?(value, option)

          moved = Map::Type.new(key: type.key, value: type.value, extra: [], options: type.options.merge(option => given))
          raise DefinitionError, "#{option}: applies to the values, not the map; did you mean #{moved.inspect}?"
        end

        # Whether `option` is the `format:` of a Time or Date item, given to the List or Map.
        def item_format?(item, option) = option == :format && Temporal::KINDS.include?(item[:kind])

        # @raise [DefinitionError] for a keyword the kind does not take, or a value of the wrong kind
        def check_constraint(type, kind, option, value)
          options = Constraints::KINDS.fetch(kind).options
          raise DefinitionError, misplaced(type, kind, option) unless options.include?(option)

          accepted = Constraints.value_of(kind, option)
          raise DefinitionError, "#{option}: must be #{accepted.expected}, got #{value.inspect}" unless accepted.check.call(value)
          return unless option == :in

          text = Constraints::KINDS.fetch(kind).text
          wrong = value.reject { |member| Constraints.member?(kind, member) && (!text || Text.valid?(member)) }
          raise DefinitionError, "in: members must be #{type.inspect} values, got #{wrong.map(&:inspect).join(', ')}" unless wrong.empty?

          # Members as the stored Set compares them (eql?): a repeated one would be stored once
          # but shown twice.
          repeated = value.tally.select { |_, count| count > 1 }.keys
          raise DefinitionError, "in: lists #{repeated.map(&:inspect).join(', ')} more than once" unless repeated.empty?
        end

        # Why `option` does not apply here: it belongs to another kind, or it is no keyword at all.
        def misplaced(type, kind, option)
          name = { list: "List", map: "Map", any_of: "AnyOf" }.fetch(kind) { type.inspect }
          if Constraints::KINDS.fetch(:list).options.include?(option) && kind != :list
            return "#{option}: applies to List, not #{name}; it goes on a List[...] or on a Field whose type is a List"
          end
          if Constraints::KINDS.fetch(:map).options.include?(option) && kind != :map
            return "#{option}: applies to Map, not #{name}; it goes where the map is used: on the Field, or in the List[...] or Map[...] that holds it"
          end
          if Constraints::OPTIONS.key?(option) || NOT_CONSTRAINTS.include?(option)
            allowed = Constraints::KINDS.fetch(kind).options
            return "#{option}: is not a constraint of #{name} fields (allowed: #{allowed.empty? ? 'none' : allowed.map { |o| "#{o}:" }.join(', ')})"
          end

          known = Constraints::OPTIONS.keys + NOT_CONSTRAINTS
          suggestion = DidYouMean::SpellChecker.new(dictionary: known.map(&:to_s)).correct(option.to_s).first
          "unknown keyword #{option}:#{"; did you mean #{suggestion}:?" if suggestion}"
        end

        # A list default: an Array whose size meets the list's constraints and whose items each
        # pass as a literal default of the item type would.
        def check_list_default(node, default)
          raise DefinitionError, "default: must be an Array, got #{default.inspect}" unless default.is_a?(Array)

          failed = node[:constraints].find { |option, declared| !Constraints.holds?(option, declared, default) }
          raise DefinitionError, "default: #{default.inspect} does not meet #{failed[0]}: #{failed[1].inspect}" if failed

          default.each { |member| check_default(node[:item], member) }
        end

        # A map default: a Hash whose size meets the map's constraints, each key an exact key of the
        # key type that meets its constraints, each value a literal default of the value type.
        def check_map_default(node, default)
          raise DefinitionError, "default: must be a Hash, got #{default.inspect}" unless default.is_a?(Hash)

          failed = node[:constraints].find { |option, declared| !Constraints.holds?(option, declared, default) }
          raise DefinitionError, "default: #{default.inspect} does not meet #{failed[0]}: #{failed[1].inspect}" if failed

          default.each do |key, value|
            check_scalar_default(node[:key], key)
            check_default(node[:value], value)
          end
        end

        def check_scalar_default(node, default)
          kind = node[:kind]
          raise DefinitionError, "default: must be finite, got #{default.inspect}" if Constraints::KINDS.fetch(kind).finite && ::Float === default && !default.finite?
          raise DefinitionError, "default: must be #{Messages::TYPES.fetch(kind)} (#{node[:type].inspect}), got #{default.inspect}" unless Constraints.member?(kind, default)
          raise DefinitionError, "default: must be valid UTF-8, got #{default.dump}" if Constraints::KINDS.fetch(kind).text && !Text.valid?(default)

          failed = node[:constraints].find { |option, declared| !Constraints.holds?(option, declared, default) }
          raise DefinitionError, "default: #{default.inspect} does not meet #{failed[0]}: #{failed[1].inspect}" if failed
        end
      end
    end
  end
end

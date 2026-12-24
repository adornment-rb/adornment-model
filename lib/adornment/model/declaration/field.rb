# frozen_string_literal: true

module Adornment
  module Model
    # `Field(type, default:, **constraints)` above one `attr_reader` declares a field.
    # The type, the options and the constraints are checked when it is written ({Schema::Nodes},
    # {Schema::Keywords}, {Schema::Defaults}), and every error names the `Field(...)` line; the reader is
    # checked when it is defined ({Attach}).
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
    # - `title:`, `description:`, `examples:`, `deprecated:`: what the field's JSON Schema says about it
    #   ({Schema::Documentation}); nothing else reads them.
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
      # @param constraints [Hash{Symbol => Object}] the type's constraints, and the
      #   {Schema::Documentation::KEYWORDS}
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
          raise DefinitionError, Schema::Keywords.misplaced_validate(type) if constraints.key?(:validate)

          raise DefinitionError, "key: must be a String of letters, digits, _, - and ., got #{key.inspect}" unless key.nil? || (key.is_a?(String) && KEY.match?(key))

          documentation = constraints.slice(*Schema::Documentation::KEYWORDS)
          constraints = constraints.except(*documentation.keys)
          node = Schema::Nodes.build(type, constraints)
          Schema::Defaults.check(node, default) unless default.equal?(NONE)
          documentation = Schema::Documentation.check(documentation)
        rescue DefinitionError => e
          raise DefinitionError, location ? "#{location}: #{e.message}" : e.message
        end
        @type = type
        @default = default unless default.equal?(NONE)
        @key = key.dup.freeze if key
        @constraints = constraints
        # Only when there is any: a subclass (adornment-api's parameters) may have such options of its own.
        @documentation = documentation unless documentation.empty?
        DECLARED_AT[self] = location if location && self.class.attaches?
      end

      # @return [Boolean] whether `default:` was given
      def default? = instance_variable_defined?(:@default)

      # @return [Object, Proc, nil] the default (deep-frozen by core), or nil without one
      def default = @default

      # @return [String, nil] the field's own name outside Ruby
      def key = @key

      # @return [Hash{Symbol => Object}] the {Schema::Documentation::KEYWORDS} it was given, `examples:` as
      #   JSON reads them back
      def documentation = @documentation || Schema::Documentation::NOTHING

      # @return [Boolean] whether the default is a factory
      def factory? = @default.is_a?(Proc)

      # @return [Boolean] whether a missing key is an error
      def required? = !default?

      # @return [Boolean] whether the value may be nil (the type is `Optional[...]`)
      def nullable? = node[:nullable]

      # @return [Boolean] whether the field is a list
      def list? = @type.is_a?(List::Type)

      # @return [Hash] the field's type as a tree, as declared ({Schema::Nodes}); the {IR} has it with
      #   final values
      def node = Schema::Nodes.build(@type, @constraints)

      # Core's attachment check: see {Attach.check!}.
      # @param site [Adornment::Core::Site]
      def validate(site)
        Attach.check!(site)
        location = take_location or return
        owner = site.owner
        (owner.instance_variable_get(:@__model_locations) || owner.instance_variable_set(:@__model_locations, {}))[site.name] = location
      end

      # Its location, no longer kept in {DECLARED_AT}: for what the field is now part of, its class or
      # a {TypeAdapter}.
      # @api private
      # @return [String, nil] "path:line", when known
      def take_location = DECLARED_AT.delete(self)
    end
  end
end

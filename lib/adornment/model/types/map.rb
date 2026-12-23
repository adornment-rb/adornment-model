# frozen_string_literal: true

module Adornment
  module Model
    # The map type: `Map[K, V, **value_constraints]`, a Hash from keys of type K to values of type
    # V (Java's `Map<K, V>`). As in `List[...]`, keyword arguments
    # constrain the type immediately to their left: those inside `Map[...]` each value (and
    # `validate:` runs on each value), `min_entries:` / `max_entries:` the map (given where it is
    # used: the `Field`, or an enclosing `List[...]` / `Map[...]`). Key constraints go in
    # `Key[T, **key_constraints]`, in the key position only.
    #
    #   Field Map[String, Integer, gt: 0], max_entries: 5
    #   Field Map[Key[String, pattern: /\A[a-z_]+\z/], Optional[List[String]]], default: nil
    #   Field Map[String, Any]
    #
    # Keys are String, Symbol or Integer, never nil. `Map[...]` only records what it is given;
    # {Field} checks it, so every error names the field's location.
    module Map
      # A map type as written: its key and value types (or {NONE}), further positional arguments,
      # keywords (constraints of the value, and `validate:`).
      Type = Data.define(:key, :value, :extra, :options) do
        # @return [String] `Map[String, Integer, gt: 0]`
        def inspect
          args = [key, value].reject { |t| t.equal?(NONE) }.map(&:inspect) + extra.map(&:inspect) + options.map { |k, v| "#{k}: #{v.inspect}" }
          "Map[#{args.join(', ')}]"
        end
        alias_method :to_s, :inspect
      end

      # The key or value type of `Map[]` or `Map[String]`, given nothing.
      NONE = Object.new
      def NONE.inspect = "(none)"
      NONE.freeze

      # @param key [Class, Module, Key::Type] the key type, or `Key[...]`
      # @param value [Class, Module, List::Type, Type] the value type
      # @return [Type] frozen
      def self.[](key = NONE, value = NONE, *extra, **options)
        Type.new(key: key, value: value, extra: extra.freeze, options: Frozen.copy(options))
      end

      def self.inspect = "Adornment::Model::Map"

      # The path element after a key that failed its own checks: `[:scores, "Bad Key", :"[key]"]`.
      KEY = :"[key]"
      # The path of a key's own error, put under the map and the key by the engines.
      KEY_PATH = [KEY].freeze

      HASH_KEYS = ::Hash.instance_method(:keys)
      HASH_VALUES = ::Hash.instance_method(:values)
      HASH_SIZE = ::Hash.instance_method(:size)
      private_constant :HASH_KEYS, :HASH_VALUES, :HASH_SIZE

      class << self
        # A map's keys, values and size, read with Hash's own methods: never a subclass's own
        # `each`, `size` or `[]`, never a default proc. The original keys are not hashed again.
        # @param hash [Hash]
        # @return [Array]
        def keys(hash) = HASH_KEYS.bind_call(hash)
        # @return [Array]
        def values(hash) = HASH_VALUES.bind_call(hash)
        # @return [Integer]
        def size(hash) = HASH_SIZE.bind_call(hash)

        # Whether `hash` can be the result itself when no key or value changes: an exact, frozen
        # Hash with no default, no default proc and no identity comparison.
        # @param hash [Hash]
        # @return [Boolean]
        def reusable?(hash)
          hash.instance_of?(::Hash) && hash.frozen? && ((dflt = hash.default) ? false : dflt.nil?) && (hash.default_proc ? false : true) &&
            !hash.compare_by_identity?
        end

        # A key as error paths hold it, as the input gave it (as the root's undeclared keys are): a
        # String subclass as a plain copy, nil wrapped ({Input::OtherKey}: a nil index means "no
        # index" in {Nested}), anything else as it is. Paths render keys without calling their methods,
        # and neither does this: a key may be a BasicObject, which has no `nil?`.
        # @param key [Object]
        # @return [Object]
        def at(key)
          if ::String === key then Coerce.plain(key)
          elsif nil.equal?(key) then Input::OtherKey.new(key)
          else key
          end
        end
      end
    end

    # The key type of a map with key constraints: `Key[T, **key_constraints]`, only as `Map`'s
    # first argument. `validate:` runs on each key.
    #
    #   Field Map[Key[String, pattern: /\A[a-z_]+\z/, validate: :normalized], Integer]
    module Key
      # A key type as written: its type (or {NONE}), further positional arguments, keywords.
      Type = Data.define(:item, :extra, :options) do
        # @return [String] `Key[String, pattern: /a/]`
        def inspect
          args = [item.equal?(NONE) ? nil : item.inspect, *extra.map(&:inspect), *options.map { |k, v| "#{k}: #{v.inspect}" }]
          "Key[#{args.compact.join(', ')}]"
        end
        alias_method :to_s, :inspect
      end

      # The type of `Key[]`, given nothing.
      NONE = Object.new
      def NONE.inspect = "(none)"
      NONE.freeze

      # @param item [Class, Module] String, Symbol or Integer
      # @return [Type] frozen
      def self.[](item = NONE, *extra, **options) = Type.new(item: item, extra: extra.freeze, options: Frozen.copy(options))

      def self.inspect = "Adornment::Model::Key"
    end
  end
end

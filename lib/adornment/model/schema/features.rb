# frozen_string_literal: true

module Adornment
  module Model
    # The schema itself is in schema/ir.rb.
    module IR
      # Feature => whether a field uses it (`features:`, what an engine must support, see
      # {Engine}), at any level of its type. Integer, Float, String and Boolean values, the
      # number, length and `in:` constraints, both key styles, `validate_json` and `to_h` are not
      # features: every engine implements them. An `AnyOf` is one feature, whatever its members
      # use: {AnyOf::Reader} reads them, not the engine.
      FIELD_FEATURES = {
        symbol: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :symbol } },
        # Time and Date values, at any level, with their formats ({Temporal}).
        temporal: ->(field) { nodes(field[:type]).any? { |node| Temporal::KINDS.include?(node[:kind]) } },
        any: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :any } },
        nullable: ->(field) { field[:type][:nullable] },
        nullable_items: ->(field) { nodes(field[:type]).drop(1).any? { |node| node[:nullable] } },
        # A literal default other than nil (`default: nil` on a nullable type is what `:nullable` covers).
        defaults: ->(field) { field.key?(:default) && !field[:default].nil? },
        default_factory: ->(field) { field.key?(:default_factory) },
        nested: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :dto } },
        lists: ->(field) { field[:type][:kind] == :list },
        nested_lists: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :list && node[:item][:kind] == :list } },
        pattern: ->(field) { nodes(field[:type]).any? { |node| node[:constraints].key?(:pattern) } },
        custom_validators: ->(field) { field.key?(:validators) },
        # `validate:` of list items and map values (a map key's are `:map_key_constraints`).
        item_validators: ->(field) { nodes(field[:type], keys: false).any? { |node| !node[:validators].empty? } },
        maps: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :map } },
        # A field written under another name outside Ruby (`key:`).
        renamed: ->(field) { field.key?(:key) },
        # `default: Unset`.
        unset: ->(field) { Unset.equal?(field[:default]) },
        any_of: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :any_of } },
        # `Key[T, ...]` with constraints or `validate:`.
        map_key_constraints: ->(field) { nodes(field[:type]).any? { |node| node[:kind] == :map && (!node[:key][:constraints].empty? || !node[:key][:validators].empty?) } }
      }.freeze
      # Feature => whether the class as a whole uses it.
      CLASS_FEATURES = {
        recursive: ->(ir) { ir[:recursive] },
        lax: ->(ir) { ir[:config][:mode] == :lax },
        forbid: ->(ir) { ir[:config][:extra] == :forbid }
      }.freeze
      # Every feature, sorted.
      FEATURES = (FIELD_FEATURES.keys + CLASS_FEATURES.keys).sort.freeze

      # @param ir [Hash] an IR without `features:` yet
      # @return [Array<Symbol>] the features it uses, sorted
      def self.features(ir)
        used = FIELD_FEATURES.select { |_, uses| ir[:fields].any?(&uses) }.keys
        used.concat(CLASS_FEATURES.select { |_, uses| uses.call(ir) }.keys)
        used.sort
      end
    end
  end
end

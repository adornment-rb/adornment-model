# frozen_string_literal: true

require "adornment/model"

module Adornment
  module Model
    # Random schemas and inputs for differential fuzzing: two generators seeded alike and run in
    # lockstep declare the same classes (each naming its own engine) and the same inputs.
    #
    #   require "adornment/model/rspec/random_schemas"
    #
    #   a, b = %i[codegen mine].map { |engine| Adornment::Model::RandomSchemas.new(Random.new(seed), engine: engine) }
    #
    # `features:` restricts the schemas to a set of {IR::FEATURES} (an engine's SUPPORTS): every
    # class the generator declares then uses only those. Without it every feature is drawn
    # (but `recursive`, `renamed`, `unset` and `any_of`, which it never declares), and a
    # seed generates the same schemas and inputs it always has. Some fields and classes describe
    # themselves ({DOCUMENTATION}), by turn and not at random, so a seed still does.
    #
    # Not loaded by `require "adornment/model"`.
    class RandomSchemas
      # The {IR::FEATURES} its classes never use.
      NEVER_DRAWN = %i[any_of renamed unset].freeze
      NAMES = %i[a b c d e f if end input errors seen v0].freeze
      PATTERNS = [/a/, /[0-9]/, /b+c/, /\A[a-c]+\z/].freeze
      POOL = [0, 1, -1, 3, 7, 10**30, 2.0, 2.5, -0.5, 0.0, Float::NAN, Float::INFINITY,
              "", "a", "ab", "abc", "bbc", "7", "+3", "-2", "007", "2.5", ".5", "5.", "1e3", "1e400", "1.5e-2",
              "true", "YES", "off", "No", "maybe", :a, :b, :ab, true, false, nil, [], {}].freeze

      # Values suited to each field type (valid, coercible text, edge cases), so a good share of
      # inputs pass and their values get compared.
      TYPED = {
        "Integer" => [0, 1, 3, 7, -1, -5, 5, 10**30, 2.0, "7", "+3", "-2", "007"],
        "Float" => [0.0, 2.5, -0.5, 1.5, 3.0, -2.5, 1, "2.5", ".5", "5.", "1e0", "-1.5e-1"],
        "String" => ["a", "ab", "abc", "bbc", "", "7", "a1", :ab],
        "Adornment::Model::Boolean" => [true, false, "true", "off", "YES", "no", "On"],
        "Symbol" => [:a, :b, :ab, "a", "b"],
        # Times and Dates (one not frozen: stored as a frozen copy), text in every format a field
        # may declare, and text no format reads (Feb 30, hour 24, a date for a time, junk).
        "Time" => [Time.utc(2026, 10, 25, 10).freeze, Time.new(2026, 1, 2, 3, 4, 5.5r, "+09:00").freeze, Time.utc(2019, 5, 6),
                   "2026-10-25T10:00:00Z", "2026-10-25T10:00:00.25+09:00", "2026-10-25T10:00:00", "2019-12-31T23:59:59-05:00",
                   "2026-02-30T10:00:00Z", "2026-10-25T24:00:00Z", "2026-10-25", "2026-10-25 10:00", "Sun, 25 Oct 2026 10:00:00 GMT",
                   "1761386400", 1761386400, 1.5, "x", Date.new(2026, 10, 25).freeze],
        "Date" => [Date.new(2026, 10, 25).freeze, Date.new(2019, 1, 1), "2026-10-25", "2024-02-29", "2026-02-29",
                   "2026-10-25T00:00:00Z", "2026-10-25T10:00:00Z", "25/10/2026", "2026-1-5", "x", 20_261_025,
                   Time.utc(2026, 10, 25).freeze],
        # Plain data only: both sides of the differential get equal inputs, not the same objects.
        "Adornment::Model::Any" => [nil, 0, 2.5, "a", :a, true, "7", [], [1, "b", nil], { "k" => [1, { "l" => "m" }] }]
      }.freeze

      # Text that is not valid UTF-8 (broken bytes, UTF-16, Latin-1) and text that is (ASCII in
      # ASCII-8BIT, non-ASCII UTF-8).
      ODD_TEXT = [(+"\xFF").force_encoding(Encoding::UTF_8), (+"ab\xC3").force_encoding(Encoding::UTF_8),
                  "true".encode(Encoding::UTF_16LE), "7".encode(Encoding::UTF_16LE), "é".encode(Encoding::ISO_8859_1),
                  (+"abc").force_encoding(Encoding::ASCII_8BIT), "café", "abé"].map(&:freeze).freeze

      # Exact-type defaults (Strings also as mutable copies, which the DTO must not keep).
      DEFAULTS = {
        "Integer" => [0, 3, -1], "Float" => [0.5, -2.0], "String" => ["a", "abc", "zz"],
        "Adornment::Model::Boolean" => [true, false], "Symbol" => %i[a zz],
        "Time" => [Time.utc(2026, 1, 1).freeze, Time.new(2025, 6, 7, 8, 9, 10, "-03:00").freeze],
        "Date" => [Date.new(2026, 1, 1).freeze, Date.new(2019, 1, 1).freeze],
        "Adornment::Model::Any" => [1, "a", [1, "b"], { "k" => [2] }]
      }.freeze
      # The field types a scalar position picks from.
      SCALAR_TYPES = [Integer, Float, String, Boolean, Symbol, Time, Date, Any].freeze
      # The key types a map picks from (String twice: twice as likely).
      KEY_TYPES = [String, String, Symbol, Integer].freeze
      # Scalar type => the features it needs (the others need none): Any takes nil, so a field of
      # it is nullable, and a list item or map value of it is a nullable item.
      FIELD_TYPE_FEATURES = { Symbol => %i[symbol], Time => %i[temporal], Date => %i[temporal], Any => %i[any nullable] }.freeze
      ITEM_TYPE_FEATURES = { Symbol => %i[symbol], Time => %i[temporal], Date => %i[temporal], Any => %i[any nullable_items] }.freeze

      # What its fields say about themselves, one after the other; a class with a description says the first
      # one's. No engine reads any of it.
      DOCUMENTATION = [{ description: "Text with \"quotes\", \#{code} and\na line." }, {}, { title: "A title", examples: [1, "a", nil, { "k" => [] }] },
                       {}, { deprecated: true }, {}].freeze

      # A String subclass value (lax: copied to a String; strict: a type error).
      SubString = Class.new(String)

      # A nested DTO's schema: a field type, turned into a class by {#model_class} (once per spec).
      Spec = Struct.new(:config, :fields)
      # A list type: `List[item, **item_constraints, validate: ...]`, its item a scalar type, a Spec
      # or another ListType; `item_validators` are validator kinds ({VALIDATORS}), or nil.
      ListType = Struct.new(:item, :item_constraints, :item_validators, :nullable_items)
      # A map field's or value's type: the key type (String, Symbol or Integer) with its constraints
      # and validator kinds, the value type (as a list's item) with its constraints and validator
      # kinds, and whether values may be nil.
      MapType = Struct.new(:key, :key_constraints, :key_validators, :value, :value_constraints, :value_validators, :nullable_values)

      # @param engine [Symbol, nil] the engine every class it declares names (nil: none, the default)
      # @param features [Array<Symbol>, nil] the {IR::FEATURES} its classes may use (nil: all)
      # @raise [ArgumentError] for a feature the IR does not have
      def initialize(random, engine: nil, features: nil)
        unknown = Array(features) - IR::FEATURES
        raise ArgumentError, "unknown features: #{unknown.inspect} (known: #{IR::FEATURES.inspect})" unless unknown.empty?

        @random = random
        @engine = engine ? { engine: engine } : {}
        @features = features&.to_h { |feature| [feature, true] }.freeze
        @scalars = types(SCALAR_TYPES, FIELD_TYPE_FEATURES)
        @items = types(SCALAR_TYPES, ITEM_TYPE_FEATURES)
        @keys = types(KEY_TYPES, FIELD_TYPE_FEATURES)
        @classes = {}.compare_by_identity
        @made = []
        @described = 0
      end

      # @return [Integer, Class] a class's place in the order this generator made its classes: the
      #   same in two generators run in lockstep from one seed (any other class as it is)
      def label(klass) = @made.index(klass) || klass

      # @return [Array<Class>] every class it has made, in order (nested and subclasses too)
      def classes = @made.dup

      attr_reader :random

      # @return [Boolean] whether its classes may use `feature` (nil: a feature-free choice)
      def allow?(feature) = @features.nil? || feature.nil? || @features.key?(feature)

      # @return [Array(Hash, Array<Array(Symbol, Class, Hash, Hash)>)] config and fields
      #   (name, type, constraints, options: optional: (an Optional[...] type), omittable: (with it,
      #   default: nil unless a default is given), default:)
      #   A nested field's type is a {Spec}, up to two levels deep, with a mode of its own.
      def schema(depth = 0)
        config = { mode: pick(allowed(lax: :lax, strict: nil)), extra: pick(allowed(ignore: nil, forbid: :forbid)),
                   keys: pick(%i[string symbol]) }
        # Nested classes are smaller, so a fair share of nested inputs passes and gets compared.
        names = NAMES.sample(random.rand(0..(depth.zero? ? 6 : 3)), random: random)
        [config, names.map { |name| [name, *field(depth)] }]
      end

      # @return [Class] a Model class for the schema (nested specs become their own classes); with
      #   `parent:` a subclass of it, declaring `fields` as its own (`config` re-included when given)
      def model_class(config, fields, parent: nil)
        klass = parent ? Class.new(parent) : Class.new
        @made << klass
        about = @made.size.odd? ? DOCUMENTATION.first : {}
        klass.include(Model[**config, **@engine, **about]) unless parent && config.empty?
        fields.each do |name, type, constraints, options|
          declared = declared(klass, name, type)
          given = options.except(:optional, :omittable)
          if options[:optional]
            # Any takes nil already: only the default makes it omittable.
            declared = Optional[declared] unless declared == Any
            given[:default] = nil if options[:omittable] && !given.key?(:default)
          end
          klass.Field(declared, **given, **constraints, **documentation)
          klass.attr_reader(name)
        end
        fields.each { |name, type, _, _| add_validators(klass, name, type) }
        klass
      end

      # The type a field declares: a Spec's class, `List[...]` for a ListType (its item validators
      # defined on `klass` as `item_<field>_<level>_<n>`), or the scalar type.
      def declared(klass, name, type, level = 1)
        return spec_class(type) if type.is_a?(Spec)
        return declared_map(klass, name, type, level) if type.is_a?(MapType)
        return type unless type.is_a?(ListType)

        written = type.item.is_a?(ListType) ? [] : type.item
        names = validator_methods(klass, :"item_#{name}_#{level}", type.item_validators, written)
        options = type.item_constraints.merge(names.empty? ? {} : { validate: names })
        item = declared(klass, name, type.item, level + 1)
        List[type.nullable_items && item != Any ? Optional[item] : item, **options]
      end

      # `Map[K or Key[K, ...], V, ...]` for a MapType, its key and value validators defined on
      # `klass` as `key_<field>_<level>_<n>` and `value_<field>_<level>_<n>`.
      def declared_map(klass, name, type, level)
        key_names = validator_methods(klass, :"key_#{name}_#{level}", type.key_validators, type.key)
        key_options = type.key_constraints.merge(key_names.empty? ? {} : { validate: key_names })
        key = key_options.empty? ? type.key : Key[type.key, **key_options]
        written = type.value.is_a?(ListType) ? [] : type.value
        value_names = validator_methods(klass, :"value_#{name}_#{level}", type.value_validators, written)
        value = declared(klass, name, type.value, level + 1)
        value = Optional[value] if type.nullable_values && value != Any
        Map[key, value, **type.value_constraints.merge(value_names.empty? ? {} : { validate: value_names })]
      end

      # Defines one singleton method per validator kind, `<prefix>_<n>`, for values of `written`.
      def validator_methods(klass, prefix, kinds, written)
        (kinds || []).each_with_index.map do |kind, n|
          method = :"#{prefix}_#{n}"
          klass.define_singleton_method(method, &VALIDATORS.fetch(kind).call(written == Integer ? Integer.singleton_class : written))
          method
        end
      end

      # A number every value has, the same in every run (no object addresses or hashes).
      def self.metric(value)
        case value
        when Array then value.size
        when InstanceMethods then 0 # a nested instance
        else value.to_s.size
        end
      end

      # What a random validator does, by kind: keep the value, reject it now and then, raise now and
      # then, or transform it within its type.
      VALIDATORS = {
        keep: ->(_type) { ->(value) { value } },
        reject: ->(_type) { ->(value) { RandomSchemas.metric(value).odd? ? Model.error("odd", code: :odd) : value } },
        raise: ->(_type) { ->(value) { (RandomSchemas.metric(value) % 3).zero? ? raise(ArgumentError, "boom") : value } },
        # Only values of the type it was written for: an inherited validator may meet a subclass's
        # redeclared field of another type (a nested DTO's to_s differs between the two sides of the differential).
        transform: lambda do |type|
          case type
          when Array then ->(value) { value.is_a?(Array) ? value.reverse : value }
          when Integer.singleton_class then ->(value) { value.is_a?(Integer) ? value + 1 : value }
          else
            { Float => ->(value) { value.is_a?(Float) ? value / 2.0 : value },
              String => ->(value) { value.is_a?(String) ? "#{value}!" : value },
              Symbol => ->(value) { value.is_a?(Symbol) ? :"#{value}x" : value },
              Time => ->(value) { value.is_a?(Time) ? value + 60 : value },
              Date => ->(value) { value.is_a?(Date) ? value + 1 : value },
              Boolean => ->(value) { [true, false].include?(value) ? !value : value } }.fetch(type, ->(value) { value })
          end
        end
      }.freeze

      # Now and then one or two validators on a field.
      def add_validators(klass, name, type)
        return unless allow?(:custom_validators) && random.rand < 0.25

        random.rand(1..2).times do |i|
          kind = pick(VALIDATORS.keys)
          klass.Validates(name)
          written = if type.is_a?(ListType) then []
                    elsif type.is_a?(MapType) then {}
                    else type
                    end
          klass.define_singleton_method(:"check_#{name}_#{i}", &VALIDATORS.fetch(kind).call(written == Integer ? Integer.singleton_class : written))
        end
      end

      # Now and then a subclass redefines one of its parent's validator methods (without Validates):
      # the child runs its own, the parent keeps the parent's.
      def redefine_validator(parent, child)
        methods = parent.schema[:fields].flat_map { |f| f[:validators] || [] }.uniq
        return if methods.empty? || random.rand < 0.5

        kind = pick(VALIDATORS.keys)
        child.define_singleton_method(pick(methods), &VALIDATORS.fetch(kind).call(nil))
      end

      # A subclass's own declarations: some of the parent's names redeclared (any type, any options),
      # some new names, in a random order; now and then other config keys.
      # @return [Array(Hash, Array, Array)] the subclass's own config keys, its own fields, and every
      #   field it has (the parent's in their places, replaced where redeclared, then the new ones)
      def child_schema(_parent_config, parent_fields)
        config = {}
        config[:extra] = pick(allowed(ignore: nil, forbid: :forbid)) if random.rand < 0.3
        config[:mode] = pick(allowed(lax: :lax, strict: nil)) if random.rand < 0.2
        taken = parent_fields.map(&:first)
        redeclared = parent_fields.select { random.rand < 0.35 }.map(&:first)
        added = (NAMES - taken).sample(random.rand(0..3), random: random)
        own = (redeclared + added).shuffle(random: random).map { |name| [name, *field(1)] }
        mine = own.to_h { |entry| [entry.first, entry] }
        all = parent_fields.map { |entry| mine.fetch(entry.first, entry) } + own.reject { |entry| taken.include?(entry.first) }
        [config, own, all]
      end

      # @return [Class] the Model class of a nested spec, built once
      def spec_class(spec) = @classes[spec] ||= model_class(spec.config, spec.fields)

      # @return [Hash, Object] an input for `fields` (now and then not a Hash, or in the other key style)
      def input(fields, keys)
        return pick([nil, 1, "x", []]) if random.rand < 0.03

        style = random.rand < 0.05 ? (keys == :string ? :symbol : :string) : keys
        out = {}
        fields.each do |name, type, constraints, _options|
          next if random.rand < 0.12

          out[style == :string ? name.to_s : name] =
            if type.is_a?(Spec) then nested_value(type, style)
            elsif type.is_a?(ListType) then list_value(type, style)
            elsif type.is_a?(MapType) then map_value(type, style)
            else value(type, constraints)
            end
        end
        if random.rand < 0.2
          extra = pick(%w[zz yy] + %i[zz] + [ODD_TEXT[0], ODD_TEXT[2]])
          out[extra] = 1
        end
        odd_hash(out)
      end

      # A Hash subclass that misreports what it holds.
      LyingHash = Class.new(Hash) do
        def [](_key) = "lie"
        def key?(_key) = true
        def size = 0
      end

      # Now and then the same pairs in a Hash with a default value, a default proc, identity keys, or
      # in a Hash subclass that lies: the outcome must be the plain Hash's.
      def odd_hash(out)
        case random.rand
        when 0...0.03 then Hash.new(pick(POOL)).update(out)
        when 0.03...0.06 then Hash.new { |_, _| pick(POOL) }.update(out)
        when 0.06...0.09 then {}.compare_by_identity.update(out.to_h { |k, v| [k.is_a?(String) ? String.new(k) : k, v] })
        when 0.09...0.11 then LyingHash.new.update(out)
        else out
        end
      end

      # @return [Array] the comparable outcome of a validate result
      def self.outcome(result)
        return [:error, result.errors.map { |e| [e.path, e.code] }] if result.is_a?(Failure)

        [:ok, values(result).transform_values { |v| norm(v) }]
      end

      # @return [Hash{Symbol => Object}] a DTO's stored field values (not {InstanceMethods#to_h}, the dump)
      def self.values(dto) = dto.class.schema[:fields].to_h { |f| [f[:name], dto.instance_variable_get(:"@#{f[:name]}")] }

      # A value with its class, recursively for nested instances; a String must be frozen.
      def self.norm(value, classes: true)
        case value
        when InstanceMethods
          [:dto, (value.class if classes), values(value).transform_values { |v| norm(v, classes: classes) }]
        when Array
          raise "unfrozen list #{value.inspect}" unless value.frozen?

          [Array, value.map { |v| norm(v, classes: classes) }]
        when Hash
          raise "unfrozen map #{value.inspect}" unless value.frozen?

          [Hash, value.map { |k, v| [k, norm(v, classes: classes)] }]
        else
          raise "unfrozen string #{value.inspect}" if value.is_a?(String) && !value.frozen?
          raise "unfrozen time #{value.inspect}" if (value.is_a?(Time) || value.is_a?(Date)) && !value.frozen?

          [value.class, value]
        end
      end

      private

      # What the next field says about itself.
      def documentation = DOCUMENTATION[(@described += 1) % DOCUMENTATION.size]

      def pick(list) = list[random.rand(list.size)]

      # @return [Array<Class>] the types in `list` whose features (`needs`) are all allowed
      def types(list, needs) = list.select { |type| needs.fetch(type, []).all? { |feature| allow?(feature) } }.freeze

      # @param choices [Hash{Symbol => Symbol, nil}] choice => the feature it needs (nil: none)
      # @return [Array<Symbol>] the choices allowed, in their order
      def allowed(choices) = choices.filter_map { |choice, feature| choice if allow?(feature) }

      # A list input: usually an Array of 0..4 item values (scalars, or nested inputs), now and then
      # not an Array; frozen now and then, with frozen items (the reuse path).
      def list_value(list, style)
        return pick([nil, "x", 1, {}]) if random.rand < 0.08

        # Items lean on their type's own values: every item of a list must pass for its values to be
        # compared.
        item = list.item
        items = Array.new(random.rand(0..4)) do
          if list.nullable_items && random.rand < 0.15 then nil
          elsif item.is_a?(Spec) then nested_value(item, style)
          elsif item.is_a?(ListType) then list_value(item, style)
          elsif item.is_a?(MapType) then map_value(item, style)
          elsif random.rand < 0.85 then pick(TYPED.fetch(item.name))
          else value(item, list.item_constraints)
          end
        end
        random.rand < 0.2 ? items.map { |x| x.is_a?(String) ? -x : x }.freeze : items
      end

      # A nested input: usually a Hash in the parent's key style, now and then not a Hash, or an
      # instance of the nested class, which passes as it is.
      def nested_value(spec, style)
        roll = random.rand
        return pick([nil, 1, "x", []]) if roll < 0.08

        hash = input(spec.fields, style)
        return hash if roll > 0.3

        # An instance, of the class or (half the time) of a subclass with a field of its own, which
        # `to_h` must never show where the parent class is declared. The subclass's field has a
        # default.
        klass = roll < 0.19 && allow?(:defaults) ? secret_class(spec) : spec_class(spec)
        hash = hash.merge(style == :string ? "secret_zz" : :secret_zz => "SECRET") if klass != spec_class(spec) && hash.is_a?(Hash)
        result = klass.public_send(style == :string ? :__model_validate_str : :__model_validate_sym, hash)
        result.failure? ? hash : result
      end

      # The field name only {#secret_class} declares.
      SECRET = :secret_zz

      # A subclass of a nested spec's class, with one field of its own (built once per spec).
      def secret_class(spec)
        (@secret ||= {}.compare_by_identity)[spec] ||= Class.new(spec_class(spec)) do
          Field(String, default: "SECRET")
          attr_reader :secret_zz
        end.tap { |klass| @made << klass }
      end

      def field(depth)
        if depth < 2 && allow?(:nested) && random.rand < 0.2
          options = nullable? && random.rand < 0.3 ? nullable : {}
          return [Spec.new(*schema(depth + 1)), {}, options]
        end
        return list_field(depth) if allow?(:lists) && random.rand < 0.15
        return map_field(depth) if allow?(:maps) && random.rand < 0.12

        type = pick(@scalars)
        constraints = constraints(type)
        [type, constraints, options(type, constraints)]
      end

      # Whether a field may be Optional[...] (or Any, which takes nil itself).
      def nullable? = allow?(:nullable)

      # A list field `[T]`: T a scalar type (with item constraints) or, now and then, a nested spec;
      # min_items / max_items now and then. No list defaults (literal ones are covered by unit specs).
      def list_field(depth)
        options = nullable? && random.rand < 0.25 ? nullable : {}
        [list_type(depth, 1), sizes, options]
      end

      # A nullable field's options: required or (now and then) omittable with default: nil.
      def nullable = { optional: true, omittable: random.rand < 0.6 }

      # A random `min_items:` / `max_items:` pair (each now and then).
      def sizes
        own = {}
        own[:min_items] = random.rand(0..2) if random.rand < 0.3
        own[:max_items] = random.rand(own.fetch(:min_items, 0)..4) if random.rand < 0.3
        own
      end

      # A list's item at `level` (1: a field's items): now and then a list again (up to three
      # levels), a nested class, or a scalar with its constraints; now and then item validators.
      def list_type(depth, level)
        roll = random.rand
        item, constraints = if level < 3 && roll < 0.15 && allow?(:nested_lists) then [list_type(depth, level + 1), sizes]
                            elsif level < 3 && roll < 0.22 && allow?(:maps) then [map_type(depth, level + 1), map_sizes]
                            elsif depth < 2 && roll < 0.35 && allow?(:nested) then [Spec.new(*schema(depth + 1)), {}]
                            else
                              scalar = pick(@items)
                              [scalar, constraints(scalar)]
                            end
        validators = (Array.new(random.rand(1..2)) { pick(VALIDATORS.keys) } if allow?(:item_validators) && random.rand < 0.15)
        ListType.new(item, constraints, validators, allow?(:nullable_items) && random.rand < 0.2)
      end

      # A map field: a MapType, min_entries / max_entries now and then.
      def map_field(depth)
        options = nullable? && random.rand < 0.25 ? nullable : {}
        [map_type(depth, 1), map_sizes, options]
      end

      # A random `min_entries:` / `max_entries:` pair (each now and then).
      def map_sizes
        own = {}
        own[:min_entries] = random.rand(0..2) if random.rand < 0.3
        own[:max_entries] = random.rand(own.fetch(:min_entries, 0)..4) if random.rand < 0.3
        own
      end

      # A map's type at `level`: a key type with its constraints now and then; a value now and then a
      # list or a map again (up to three levels), a nested class, or a scalar (Any too).
      def map_type(depth, level)
        key = pick(@keys)
        key_constraints = allow?(:map_key_constraints) && random.rand < 0.4 ? constraints(key) : {}
        roll = random.rand
        value, value_constraints = if level < 3 && roll < 0.12 then [list_type(depth, level + 1), sizes] # :maps covers it
                                   elsif level < 3 && roll < 0.22 then [map_type(depth, level + 1), map_sizes]
                                   elsif depth < 2 && roll < 0.35 && allow?(:nested) then [Spec.new(*schema(depth + 1)), {}]
                                   else
                                     scalar = pick(@items)
                                     [scalar, constraints(scalar)]
                                   end
        key_validators = (Array.new(random.rand(1..2)) { pick(VALIDATORS.keys) } if allow?(:map_key_constraints) && random.rand < 0.1)
        value_validators = (Array.new(random.rand(1..2)) { pick(VALIDATORS.keys) } if allow?(:item_validators) && random.rand < 0.15)
        MapType.new(key, key_constraints, key_validators, value, value_constraints, value_validators,
                    allow?(:nullable_items) && random.rand < 0.2)
      end

      # A map input: usually a Hash of 0..4 entries whose keys are exact, coercible, of another
      # type, or the same as another once converted; now and then not a Hash, an odd Hash, frozen.
      def map_value(map, style)
        return pick([nil, "x", 1, []]) if random.rand < 0.08

        out = {}
        random.rand(0..4).times do
          out[map_key(map.key)] =
            if map.nullable_values && random.rand < 0.15 then nil
            elsif map.value.is_a?(Spec) then nested_value(map.value, style)
            elsif map.value.is_a?(ListType) then list_value(map.value, style)
            elsif map.value.is_a?(MapType) then map_value(map.value, style)
            elsif random.rand < 0.85 then pick(TYPED.fetch(map.value.name))
            else value(map.value, map.value_constraints)
            end
        end
        out = odd_hash(out) if random.rand < 0.3
        random.rand < 0.2 ? out.freeze : out
      end

      # Keys a map of each key type gets: exact, coercible, of another type.
      MAP_KEYS = {
        "String" => ["a", "b", "ab", "abc", "Bad Key", "", :a, :b, 1, [1]],
        "Symbol" => [:a, :b, :ab, "a", "c", 1],
        "Integer" => [1, 2, 3, -1, "1", "02", 2.0, "x", :a, nil]
      }.freeze

      def map_key(type) = pick(MAP_KEYS.fetch(type.name))

      # A literal default that breaks the field's type or constraints is a definition error (tested on
      # its own), so it is replaced by none; the shared constraint table decides, as Field does.
      def options(type, constraints)
        out = raw_options(type)
        default = out[:default]
        return out if default.nil? || default.is_a?(Proc)

        out.delete(:default) unless valid_default?(type, constraints, default)
        out
      end

      def valid_default?(type, constraints, default)
        table = Constraints
        kind = table::SCALARS.fetch(type)
        return true if kind == :any

        table.member?(kind, default) && (!table::KINDS.fetch(kind).text || Text.valid?(default)) &&
          constraints.all? { |option, declared| option == :format || table.holds?(option, declared, default) }
      end

      def raw_options(type)
        out = {}
        out.update(nullable) if nullable? && random.rand < 0.25
        roll = random.rand
        value = pick(DEFAULTS.fetch(type.name))
        if roll < 0.25 && allow?(:defaults)
          out[:default] = if out[:optional] && random.rand < 0.2 then nil
                          elsif value.is_a?(String) && random.rand < 0.5 then String.new(value)
                          else value
                          end
        elsif roll >= 0.25 && roll < 0.35 && allow?(:default_factory)
          out[:default] = value.is_a?(String) ? -> { String.new(value) } : -> { value }
        end
        out
      end

      # Constraint drawers by field type name (the others get none).
      CONSTRAINTS = {
        "Integer" => :number_constraints, "Float" => :number_constraints,
        "String" => :string_constraints, "Symbol" => :symbol_constraints,
        "Time" => :temporal_constraints, "Date" => :temporal_constraints
      }.freeze

      # `format:` choices by type: every named format and a strptime pattern or two.
      FORMATS = {
        "Time" => [[:unix], %i[iso8601 unix], ["%Y-%m-%d %H:%M"], [:httpdate, :iso8601], ["%d/%m/%Y %H:%M", :rfc2822]],
        "Date" => [["%d/%m/%Y"], ["%d/%m/%Y", :iso8601], ["%Y%m%d"]]
      }.freeze
      # Bounds by type.
      BOUNDS = {
        "Time" => [Time.utc(2020).freeze, Time.utc(2026, 10, 25, 10).freeze, Time.new(2026, 6, 1, 0, 0, 0, "+09:00").freeze],
        "Date" => [Date.new(2020).freeze, Date.new(2026, 10, 25).freeze, Date.new(2026, 1, 1).freeze]
      }.freeze

      def constraints(type)
        out = {}
        drawer = CONSTRAINTS[type.name]
        send(drawer, type, out) if drawer
        out
      end

      def number_constraints(type, out)
        number = -> { type == Float ? (random.rand(-30..30) / 10.0) : random.rand(-5..5) }
        %i[gt ge lt le].each { |o| out[o] = number.call if random.rand < 0.25 }
        out[:in] = Array.new(random.rand(1..3)) { number.call }.uniq if random.rand < 0.15
      end

      def string_constraints(_type, out)
        out[:min_length] = random.rand(0..3) if random.rand < 0.3
        out[:max_length] = random.rand(0..4) if random.rand < 0.3
        out[:pattern] = pick(PATTERNS) if allow?(:pattern) && random.rand < 0.25
        out[:in] = %w[a ab abc bbc].sample(random.rand(1..3), random: random) if random.rand < 0.15
      end

      def temporal_constraints(type, out)
        %i[gt ge lt le].each { |o| out[o] = pick(BOUNDS.fetch(type.name)) if random.rand < 0.2 }
        out[:format] = pick(FORMATS.fetch(type.name)) if random.rand < 0.3
      end

      def symbol_constraints(_type, out)
        out[:in] = %i[a b ab].sample(random.rand(1..3), random: random) if random.rand < 0.4
      end

      def value(type, _constraints)
        return any_value if type == Any

        roll = random.rand
        # Integers beyond the Float range (Infinity after coercion).
        if roll < 0.02 then pick([10**400, -10**400])
        elsif roll < 0.05 then pick(ODD_TEXT)
        elsif roll < 0.06 then SubString.new(pick(%w[a ab abc]))
        elsif roll < 0.12 then String.new(pick(%w[a ab abc bbc 7])) # mutable
        elsif roll < 0.7 then pick(TYPED.fetch(type.name))
        else pick(POOL)
        end
      end

      # An Any value: plain data, mutable now and then (stored as a frozen copy), odd text, String
      # subclasses, and now and then nested deeper than max_depth.
      def any_value
        roll = random.rand
        if roll < 0.03 then (1..70).reduce(1) { |inner, _| [inner] }
        elsif roll < 0.08 then pick(ODD_TEXT)
        elsif roll < 0.12 then SubString.new(pick(%w[a ab]))
        elsif roll < 0.3 then [String.new("x"), { "k" => String.new(pick(%w[y z])), "l" => [String.new("w")] }]
        else pick(TYPED.fetch("Adornment::Model::Any"))
        end
      end
    end
  end
end

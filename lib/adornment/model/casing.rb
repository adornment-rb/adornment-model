# frozen_string_literal: true

require "monitor"

module Adornment
  module Model
    # Key casing: a class's String keys written in a casing other than the declared names, for
    # one caller, without changing the class. `UserIn.cased(:camel)` (a {Variant}) reads
    # `{"fullName" => ...}` and writes `{"fullName" => ...}`; the class itself, `to_h` and every
    # other caller keep `full_name`.
    #
    # A casing renames, both ways:
    # - fields: `created_at` is `createdAt` (`:camel`), `CreatedAt` (`:pascal`), `created-at`
    #   (`:kebab`) or `created_at` (`:snake`). A field's own `key:` is kept. Input that uses the
    #   declared name of a renamed field sends an undeclared key (`extra_forbidden` under
    #   `extra: :forbid`, else ignored).
    # - map keys (`Map[String, ...]`): String keys are read into snake_case and written in the
    #   casing (Symbols too, written as Strings). Two keys that are one once read are a
    #   `duplicate_key` error; two that are one once written raise {KeyConflict}. Integer keys
    #   are kept.
    #
    # `Any` values are data and keep their keys; a model instance inside one is written in the
    # casing. Error paths name the keys as they were sent.
    #
    # Each casing compiles once per class, when first asked for, with the class's engine
    # (`install_casing`); nested classes get the same casing. Words are split at `_`, `-`,
    # whitespace and case changes (`HTTPServer` is `http`, `server`); digits stay with the word
    # before them, so `line_1` and `line1` are both `line1` in camelCase.
    module Casing
      # The casings, and `:declared` (the names as declared: no renaming).
      STYLES = %i[declared snake camel pascal kebab].freeze
      # The casings that rename.
      RENAMING = (STYLES - [:declared]).freeze

      # The pattern each casing's map keys match (JSON Schema's `propertyNames`).
      PATTERNS = {
        snake: "^[a-z0-9]+(_[a-z0-9]+)*$", kebab: "^[a-z0-9]+(-[a-z0-9]+)*$",
        camel: "^[a-z][a-zA-Z0-9]*$", pascal: "^[A-Z][a-zA-Z0-9]*$"
      }.freeze

      ACRONYM = /([A-Z]+)([A-Z][a-z])/
      CASE_CHANGE = /([a-z\d])([A-Z])/
      SEPARATORS = /[_\-\s]+/
      # Names whose words need no general split ({.convert}'s fast paths, which give what the
      # general one gives): snake_case, kebab-case, and camelCase or PascalCase with no two
      # capitals together.
      SNAKE = /\A[a-z0-9]+(?:_[a-z0-9]+)*\z/
      KEBAB = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/
      CAPITALIZED = /\A(?:[a-z][a-z0-9]*|[A-Z][a-z0-9]+)(?:[A-Z][a-z0-9]+)*\z/
      WORD_START = /(?<=[a-z0-9])[A-Z]/
      private_constant :ACRONYM, :CASE_CHANGE, :SEPARATORS, :SNAKE, :KEBAB, :CAPITALIZED, :WORD_START

      # Map keys as read or written, per casing: the keys a service sees repeat on every request.
      # Bounded, so that keys a client makes up cannot grow it: up to KEY_CACHE_SIZE keys of up to
      # KEY_CACHE_LENGTH characters each. A full cache is emptied and filled again: the keys that repeat
      # come back with the next requests, and keys a client made up cannot keep the others out for the
      # life of the process. (Model classes are not used from non-main Ractors.)
      KEY_CACHE = RENAMING.to_h { |casing| [casing, {}] }.freeze
      KEY_CACHE_SIZE = 4096
      KEY_CACHE_LENGTH = 64
      private_constant :KEY_CACHE, :KEY_CACHE_SIZE, :KEY_CACHE_LENGTH

      # Two map keys that one casing writes as one key (an output the casing cannot write).
      class KeyConflict < StandardError; end

      # The compilation's own: each may need the other's work, and two locks could wait for each other.
      LOCK = Compilation::LOCK
      private_constant :LOCK

      class << self
        # @param name [String, Symbol]
        # @return [Array<String>] its words, downcased
        def words(name)
          name.to_s.gsub(ACRONYM, '\1_\2').gsub(CASE_CHANGE, '\1_\2').split(SEPARATORS).reject(&:empty?).map(&:downcase)
        end

        # @param name [String, Symbol]
        # @param casing [Symbol] one of {RENAMING}
        # @return [String]
        def convert(name, casing)
          name = name.name if ::Symbol === name
          fast = fast_convert(name, casing) if ::String === name
          return fast if fast

          words = words(name)
          return name.to_s if words.empty?

          case casing
          when :snake then words.join("_")
          when :kebab then words.join("-")
          when :camel then words.first + words.drop(1).map(&:capitalize).join
          when :pascal then words.map(&:capitalize).join
          else raise ArgumentError, "unknown casing #{casing.inspect}"
          end
        end

        # @param casing [Object]
        # @return [String, nil] what is wrong with a casing, or nil
        def problem(casing)
          "must be one of #{STYLES.map(&:inspect).join(', ')}, got #{casing.inspect}" unless STYLES.include?(casing)
        end

        # The field's String key in a casing: its own `key:`, else its name in the casing.
        # @param klass [Class] the Model class declaring it
        # @param field [Hash] its IR field
        # @param casing [Symbol, nil] nil or `:declared`: {IR.key}
        # @return [String]
        def key(klass, field, casing)
          return IR.key(field) if casing.nil? || casing == :declared
          return field[:key] if field.key?(:key)

          convert(field[:name], casing)
        end

        # The class's IR with each field's `key:` in the casing (only where it differs from the
        # name, as {IR} keeps it), built once per class and casing. What the engines compile a
        # casing from.
        # @param klass [Class] a compiled Model class
        # @param casing [Symbol] one of {RENAMING}
        # @return [Hash] frozen
        # @raise [DefinitionError] when two fields have one key in the casing
        def ir(klass, casing)
          cache = klass.instance_variable_get(:@__model_cased_ir)
          return cache[casing] if cache&.key?(casing)

          LOCK.synchronize do
            cache = klass.instance_variable_get(:@__model_cased_ir) || {}
            cache[casing] ||= build_ir(klass, casing)
            klass.instance_variable_set(:@__model_cased_ir, cache)
            cache[casing]
          end
        end

        # A map key as read in a casing: a String into snake_case; any other key as it is. The key is as
        # the input gave it, not checked yet, so text without words to convert ({.words?}) also stays as
        # it is, for the key's own check to refuse.
        # @api private
        def read_key(key) = ::String === key ? cached_key(key, :snake) : key

        # A map key as written in a casing: a String or Symbol as a String in the casing (as it is
        # without words to convert); any other key as it is.
        # @api private
        def write_key(key, casing) = ::String === key || ::Symbol === key ? cached_key(key, casing) : key

        # @api private
        # @param key [String, Symbol]
        # @return [String] never of a subclass, nor the caller's own String made frozen
        def cached_key(key, casing)
          cache = KEY_CACHE.fetch(casing)
          # A String subclass as a plain copy before the lookup, which would call its own `eql?`.
          key = ::String.new(key) if ::String === key && !key.instance_of?(::String)
          found = cache[key]
          return found if found

          name = ::Symbol === key ? key.name : key
          return name unless words?(name)

          converted = -convert(name, casing) # a frozen copy: `convert` may return the name itself
          if name.length <= KEY_CACHE_LENGTH
            cache.clear if cache.size >= KEY_CACHE_SIZE
            cache[key] = converted
          end
          converted
        end

        # Whether text can have words to convert: not empty, valid, and in an encoding the patterns
        # above can read (UTF-16 is not one). Other text is never cached: an empty String equals one in
        # any encoding.
        # @api private
        def words?(text) = !text.empty? && text.encoding.ascii_compatible? && text.valid_encoding?

        # @param klass [Class] a Model class
        # @param casing [Symbol] one of {STYLES}
        # @return [Variant] the class read and written in the casing (one per class and casing)
        # @raise [ArgumentError] for an unknown casing, or a class with `keys: :symbol`
        # @raise [Engine::Unsupported] when the class's engine cannot compile casings
        def variant(klass, casing)
          raise ArgumentError, "casing #{problem(casing)}" if problem(casing)

          cache = klass.instance_variable_get(:@__model_variants)
          return cache[casing] if cache&.key?(casing)

          Compilation.compile(klass)
          LOCK.synchronize do
            cache = klass.instance_variable_get(:@__model_variants) || {}
            unless cache.key?(casing)
              install([klass], casing)
              cache = cache.merge(casing => Variant.new(klass, casing)).freeze
              klass.instance_variable_set(:@__model_variants, cache)
            end
            cache[casing]
          end
        end

        # One stored value as `to_wire` writes it in a casing, by its IR type node.
        # @api private Kept for adornment-api 0.1; {Serializer#value} does it.
        # @raise [KeyConflict]
        def dump(node, value, casing) = Serializer::TO_WIRE.fetch(casing).value(node, value)

        # A map as a new Hash, its keys written in a casing and its values what the block gives.
        # @api private
        # @raise [KeyConflict]
        def write_map(map, casing)
          out = {}
          map.each_pair do |key, item|
            written = write_key(key, casing)
            if out.key?(written)
              first = map.each_key.find { |each| write_key(each, casing) == written }
              raise KeyConflict, "map keys #{first.inspect} and #{key.inspect} are both #{written.inspect} in #{casing} casing"
            end

            out[written] = yield(item)
          end
          out
        end

        # Compiles a casing on compiled classes and every class they nest. All of them are checked
        # first: a class that cannot have the casing raises before any is compiled, on every call. Classes
        # that have it return at once, without the lock.
        # @api private
        # @param classes [Array<Class>]
        # @param casing [Symbol] one of {STYLES}
        # @return [void]
        # @raise [ArgumentError, DefinitionError, Engine::Unsupported] (see {.variant})
        def install(classes, casing)
          return if casing == :declared || classes.all? { |each| installed(each).include?(casing) }

          LOCK.synchronize do
            all = with_nested(classes)
            all.each { |each| check!(each, casing) }
            missing = all.reject { |each| installed(each).include?(casing) }
            missing.each { |each| install_one(each, casing) }
            # Last, for a class that has the casing is used without the lock, and uses those it nests.
            missing.each { |each| each.instance_variable_set(:@__model_casings, [*installed(each), casing].freeze) }
          end
        end

        private

        def build_ir(klass, casing)
          ir = klass.schema
          fields = ir[:fields].map do |field|
            key = key(klass, field, casing)
            next field if key == IR.key(field)

            (key == field[:name].name ? field.except(:key) : field.merge(key: key.freeze)).freeze
          end
          fields.group_by { |field| IR.key(field) }.each do |key, same|
            next if same.size == 1

            raise DefinitionError, "#{Shared.label(klass)}: fields #{same.map { |f| f[:name].inspect }.join(' and ')} " \
                                   "are both #{key.inspect} in #{casing} casing; give one a key:"
          end
          ir.merge(fields: fields.freeze).freeze
        end

        # @return [Array<Class>] the classes and those they nest, at any depth, each once
        def with_nested(classes)
          classes = classes.dup
          classes.each { |each| classes.concat(IR.nested(each.schema, members: true) - classes) } # visits those it adds
        end

        def installed(klass) = klass.instance_variable_get(:@__model_casings) || []

        def check!(klass, casing)
          if klass.schema[:config][:keys] == :symbol
            raise ArgumentError, "#{Shared.label(klass)} reads Symbol keys (keys: :symbol): a casing renames String keys only"
          end

          name = Engine.resolve(klass)
          unless Engine.fetch(name).respond_to?(:install_casing)
            raise Engine::Unsupported, "engine #{name.inspect} does not support casings, used by #{Shared.label(klass)}"
          end

          ir(klass, casing) # raises when two fields have one key
        end

        def install_one(klass, casing)
          Serializer::TO_WIRE.fetch(casing).install(klass, klass.schema)
          Shared::Validation.install_casing(klass, klass.schema, casing)
          Engine.fetch(Engine.resolve(klass)).install_casing(klass, ir(klass, casing), casing)
        end

        # The common names (map keys on every request) without the general split: a snake_case
        # name in any casing, a kebab-case or simple camelCase/PascalCase one into snake_case.
        # @return [String, nil] nil: use the general split
        def fast_convert(name, casing)
          if SNAKE.match?(name)
            case casing
            when :snake then name
            when :kebab then name.tr("_", "-")
            when :camel then join_capitalized(name.split("_"), 1)
            when :pascal then join_capitalized(name.split("_"), 0)
            end
          elsif casing == :snake
            if CAPITALIZED.match?(name)
              snake = name.gsub(WORD_START, '_\0')
              snake.downcase!
              snake
            elsif KEBAB.match?(name)
              name.tr("-", "_")
            end
          end
        end

        def join_capitalized(words, from)
          index = from
          while index < words.size
            words[index].capitalize!
            index += 1
          end
          words.join
        end
      end

      # One Model class read and written in one casing ({Casing.variant}; `UserIn.cased(:camel)`).
      # Frozen; its methods call the class's compiled casing directly.
      class Variant
        # @return [Class]
        attr_reader :model
        # @return [Symbol]
        attr_reader :casing

        # @api private
        def initialize(model, casing)
          @model = model
          @casing = casing
          define_entries
          freeze
        end

        # @!method validate(input)
        #   @param input [Object] String-keyed input in the casing
        #   @return [InstanceMethods, Failure]
        # @!method validate_to_wire(input)
        #   `validate` (the class's own: declared names) and {#to_wire} in one pass, for output.
        #   @param input [Object]
        #   @return [Hash, Failure]
        #   @raise [KeyConflict]
        # @!method validate_attributes_to_wire(input)
        #   The same for an application object ({Attributes}): the class's `validate_attributes` and
        #   {#to_wire} in one pass.
        #   @param input [Object]
        #   @return [Hash, Failure]
        #   @raise [KeyConflict]
        # @!method to_wire(instance)
        #   @param instance [InstanceMethods] an instance of the class (or of a subclass)
        #   @return [Hash] its fields under their keys in the casing, at every level
        #   @raise [KeyConflict]

        # @return [InstanceMethods] the instance
        # @raise [ValidationError]
        def validate!(input)
          result = validate(input)
          raise ValidationError.new(@model, result) if result.instance_of?(Failure)

          result
        end

        # @param source [String] JSON text, keys in the casing
        # @return [InstanceMethods, Failure]
        def validate_json(source)
          input = JSONInput.parse(source, false, @model)
          input.instance_of?(Failure) ? input : json(input)
        end

        # Generates {#validate_to_wire} now, where the engine generates it on first use: for callers
        # that compile everything up front (adornment-api, when the app is built).
        # @return [Variant] self
        def compile_wire!
          engine = Engine.fetch(Engine.resolve(@model))
          engine.install_wire(@model, @casing) if @casing != :declared && engine.respond_to?(:install_wire)
          self
        end

        # The same for {#validate_attributes_to_wire}, in the class and every class nested in it.
        # @return [Variant] self
        def compile_attributes!
          Compilation.compile_attributes(@model, (@casing unless @casing == :declared))
          self
        end

        # @param mode [Symbol] `:input` or `:output`
        # @return [Hash] the class's JSON Schema in the casing
        def json_schema(mode: :input)
          generator = JSONSchema::Generator.new(root: [@model, mode], casing: @casing)
          schema = generator.object(@model, mode)
          defs = generator.definitions
          defs.empty? ? schema : schema.merge("$defs" => defs.sort.to_h)
        end

        def inspect = "#<Adornment::Model::Casing::Variant #{Shared.label(@model)} #{@casing}>"

        private

        # The entry points, as calls of the class's methods for this casing (or, declared, its own).
        def define_entries
          if @casing == :declared
            define_singleton_method(:validate) { |input| @model.validate(input) }
            define_singleton_method(:json) { |input| @model.__send__(:__model_json, input) }
            define_singleton_method(:to_wire) { |instance| @model.__model_to_wire(instance) }
            define_singleton_method(:validate_to_wire) do |input|
              result = @model.validate(input)
              result.instance_of?(Failure) ? result : @model.__model_to_wire(result)
            end
            define_singleton_method(:validate_attributes_to_wire) do |input|
              result = @model.validate_attributes(input)
              result.instance_of?(Failure) ? result : @model.__model_to_wire(result)
            end
          else
            instance_eval(<<~RUBY, __FILE__, __LINE__ + 1)
              def validate(input) = @model.__model_validate_str_#{@casing}(input)
              def json(input) = @model.__model_json_str_#{@casing}(input)
              def to_wire(instance) = @model.__model_to_wire_#{@casing}(instance)
              def validate_to_wire(input) = @model.__model_validate_to_wire_#{@casing}(input)
              def validate_attributes_to_wire(input) = @model.__model_validate_attributes_to_wire_#{@casing}(input)
            RUBY
          end
          singleton_class.send(:private, :json)
        end
      end
    end
  end
end

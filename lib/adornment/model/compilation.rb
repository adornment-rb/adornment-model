# frozen_string_literal: true

module Adornment
  module Model
    # Turning a declared class into a working one, once: on its first use (the {Stubs}), or for
    # every class at boot ({Model.compile_all!}).
    #
    # {.compile}: check the declarations are complete, compile the ancestors, build the {IR},
    # resolve the engine ({Engine.resolve}), check it supports the IR's features, compile the
    # nested classes, install the shared methods ({Shared}), let the
    # engine install its methods, check it installed every {Engine::REQUIRED} one, and bind
    # `validate` to the key style. A compiled class's fields are fixed (see {Attach.check!}).
    module Compilation
      # Serializes compilation: one class compiles at a time, and a nested class can compile while
      # its parent does (reentrant).
      LOCK = Monitor.new
      # Every class that included `Model[...]`, held weakly (keys and values are the class).
      REGISTRY = ObjectSpace::WeakMap.new

      # Key style => the suffix of the engine methods that read it.
      KEY_STYLES = { string: "str", symbol: "sym" }.freeze

      MODULE_NAME = Module.instance_method(:name)
      private_constant :MODULE_NAME

      # The methods compilation replaces. Each class has its own copy ({.install_stubs}): through
      # singleton inheritance a subclass would otherwise run its parent's installed methods.
      # Each compiles the class, then calls the method again, now the installed one.
      module Stubs
        # @param input [Hash] keys in the configured style (`keys:`)
        # @return [self, Failure] a frozen instance, or every error with its path
        def validate(input) = __model_compile!.validate(input)

        # @param input [Hash]
        # @return [self]
        # @raise [ValidationError]
        def validate!(input) = __model_compile!.validate!(input)

        # `validate(input)` then `to_h`, in one pass (Pydantic's `dump_python` of validated input):
        # the Hash `to_h` would give (Symbol keys, nested values dumped by their declared classes),
        # or the same {Failure} `validate` returns. No instance is built when the engine has its own
        # (codegen does), and the Hash may hold the input's own Strings, Arrays and Hashes, where
        # `validate` stores frozen copies and `to_h` new lists: dump it, don't keep it.
        # @param input [Hash] keys in the configured style (`keys:`)
        # @return [Hash{Symbol => Object}, Failure]
        def validate_to_h(input) = __model_compile!.validate_to_h(input)

        # Parses `source` with JSON.parse and validates the document (see {JSONInput}): the result of
        # `validate(JSON.parse(source))`, without the checks JSON.parse's plain output never needs.
        # A source that is not a String is a `json_type` Failure, one that is not JSON a `json_invalid` one;
        # nothing raises.
        # @param source [String]
        # @return [self, Failure]
        def validate_json(source) = __model_compile!.validate_json(source)

        # @param source [String]
        # @return [self]
        # @raise [ValidationError]
        def validate_json!(source) = __model_compile!.validate_json!(source)

        # `User.new(id: 1, name: "Ada")`: validates the keywords (symbol keys, whatever `keys:` is).
        # @return [self]
        # @raise [ValidationError]
        def new(**fields) = __model_compile!.new(**fields)

        # @api private
        def __model_validate_str(input) = __model_compile!.__model_validate_str(input)
        # @api private
        def __model_validate_sym(input) = __model_compile!.__model_validate_sym(input)
        # @api private
        # The key-style alias `validate_json` calls: a stub too, so a `validate_json` installed
        # while the class is still compiling waits for it (and a subclass never runs its parent's).
        def __model_json(input) = __model_compile!.__model_json(input)
        # @api private
        def __model_json_str(input) = __model_compile!.__model_json_str(input)
        # @api private
        def __model_json_sym(input) = __model_compile!.__model_json_sym(input)
        # @api private
        def __model_validate_to_h_str(input) = __model_compile!.__model_validate_to_h_str(input)
        # @api private
        def __model_validate_to_h_sym(input) = __model_compile!.__model_validate_to_h_sym(input)
        # @api private
        # @param dto [InstanceMethods] an instance of this class or of a subclass
        # @return [Hash{Symbol => Object}] this class's declared fields of `dto` (see {InstanceMethods#to_h})
        def __model_dump(dto) = __model_compile!.__model_dump(dto)
      end

      class << self
        # @param klass [Class]
        # @return [void]
        def register(klass)
          REGISTRY[klass] = klass
        end

        # Gives a subclass its own copy of every stub.
        # @param klass [Class]
        # @return [void]
        def install_stubs(klass)
          Stubs.instance_methods(false).each { |name| klass.define_singleton_method(name, Stubs.instance_method(name)) }
        end

        # Compiles `klass` unless it is compiled already, or being compiled further up this call
        # (a class nested in itself, directly or through others). A compiled class returns at once,
        # without the lock: `schema` reads come here on every call (adornment-api's output reader
        # reads it per request), and {#compile!} marks a class compiled only after its schema is set.
        # @param klass [Class]
        # @return [Class] klass
        # @raise [DefinitionError] for a declaration that cannot compile
        # @raise [NotImplementedError] for features the class's engine does not support
        def compile(klass)
          return klass if klass.model_compiled?

          LOCK.synchronize do
            next if klass.model_compiled? || klass.instance_variable_get(:@__model_compiling)

            klass.instance_variable_set(:@__model_compiling, true)
            begin
              compile!(klass)
            ensure
              klass.remove_instance_variable(:@__model_compiling)
            end
          end
          klass
        end

        # Points `validate_to_h` at the class's current `__model_validate_to_h_*` method. An alias
        # copies the method it names, so an engine that replaces those methods after compiling
        # (codegen generates them on their first call) calls this again; otherwise
        # `validate_to_h` keeps running the replaced one.
        # @api private
        # @param klass [Class]
        # @param keys [Symbol] the class's key style
        # @return [void]
        def bind_validate_to_h(klass, keys = klass.schema[:config][:keys])
          klass.singleton_class.alias_method(:validate_to_h, :"__model_validate_to_h_#{KEY_STYLES.fetch(keys)}")
        end

        # Compiles `klass` and gives it, and every class nested in it, the dump methods behind
        # `validate_to_h` now (an engine that generates them on first use, as codegen does, has an
        # `install_to_h(klass)`): for an app that must not compile at request time.
        # @param klass [Class]
        # @return [Class] klass
        def compile_to_h(klass, seen = {}.compare_by_identity)
          return klass if seen.key?(klass)

          seen[klass] = true
          compile(klass)
          engine = Engine.fetch(Engine.resolve(klass))
          engine.install_to_h(klass) if engine.respond_to?(:install_to_h)
          IR.nested(klass.schema).each { |nested| compile_to_h(nested, seen) }
          klass
        end

        private

        def compile!(klass)
          check_pending!(klass)
          # Ancestors first: compiling a class locks the schemas it inherits (a Field added to an
          # ancestor afterwards raises, see {Attach.check!}).
          IR.lineage(klass)[0...-1].each { |ancestor| compile(ancestor) }
          ir = IR.build(klass)
          name = Engine.resolve(klass)
          engine = Engine.fetch(name)
          Engine.check_supported!(name, engine, klass, ir)
          # Nested classes first, so their definition errors surface here (their methods are
          # called by name at run time, so the order does not matter otherwise).
          IR.nested(ir).each { |nested| compile(nested) }
          # Read by `validate_json`, which is callable (without the lock) once Shared installs it.
          klass.instance_variable_set(:@__model_symbolize, ir[:config][:keys] == :symbol)
          Shared.install(klass, ir)
          engine.install(klass, ir)
          Engine.check_installed!(name, klass)
          bind_key_style(klass, ir[:config][:keys])
          klass.instance_variable_set(:@__model_schema, ir)
          klass.instance_variable_set(:@__model_compiled, true)
        end

        # `validate`, `validate_to_h` and `__model_json` read the class's key style.
        def bind_key_style(klass, keys)
          suffix = KEY_STYLES.fetch(keys)
          klass.singleton_class.alias_method(:validate, :"__model_validate_#{suffix}")
          klass.singleton_class.alias_method(:__model_json, :"__model_json_#{suffix}")
          bind_validate_to_h(klass, keys)
        end

        # Declarations still waiting for a method would attach to an installed method: a `Field`
        # without its reader, or any other annotation declared last in the class body.
        def check_pending!(klass)
          return if klass.pending_adornments.empty?

          begin
            klass.verify_adornments!
          rescue Adornment::LeftoverAnnotations => e
            raise DefinitionError, "#{label(klass)}: a declaration has no method after it " \
                                   "(a Field needs exactly one `attr_reader` below it):\n#{e.message}"
          end
        end

        def label(klass) = MODULE_NAME.bind_call(klass) || "anonymous DTO class"
      end
    end
  end
end

# frozen_string_literal: true

module Adornment
  module Model
    # Turning a declared class into a working one, once: on its first use (the {Stubs}), or for
    # every class at boot ({Model.compile_all!}).
    #
    # {.compile}: check the declarations are complete, compile the ancestors, build the {IR},
    # resolve the engine ({Engine.resolve}), check it supports the IR's features, compile the
    # nested classes, install the shared methods ({Shared}), let the
    # engine install its methods, check it installed every {Engine::REQUIRED} one, and give the class
    # its {ENTRY_POINTS}. A compiled class's fields are fixed (see {Attach.check!}).
    #
    # Everything installed is named `__model_*`. An entry point, `validate` say, is another name of
    # `__model_validate`, unless the class has a `validate` of its own ({.own?}): that one stays, and its
    # `super` gets to `__model_validate` through the {Stubs}.
    module Compilation
      # Serializes compilation: one class compiles at a time, and a nested class can compile while
      # its parent does (reentrant).
      LOCK = Monitor.new
      # Every class that included `Model[...]`, held weakly (keys and values are the class).
      REGISTRY = ObjectSpace::WeakMap.new

      # Key style => the suffix of the engine methods that read it.
      KEY_STYLES = { string: "str", symbol: "sym" }.freeze

      # The public methods a class is validated with. Each is `__model_<name>` of the compiled class.
      ENTRY_POINTS = %i[validate validate! validate_to_h validate_attributes validate_attributes_to_h validate_json validate_json! new].freeze

      MODULE_NAME = Module.instance_method(:name)
      private_constant :MODULE_NAME

      # What a class answers with until it is compiled, and what `super` calls in an entry point of the
      # class's own. Each compiles the class if need be, then calls the installed `__model_*` method.
      # A subclass has a copy of the module ({.install_stubs}): through singleton inheritance it would
      # otherwise run its parent's installed methods.
      module Stubs
        # @param input [Hash] keys in the configured style (`keys:`)
        # @return [self, Failure] a frozen instance, or every error with its path
        def validate(input) = __model_compile!.__model_validate(input)

        # @param input [Hash]
        # @return [self]
        # @raise [ValidationError]
        def validate!(input) = __model_compile!.__model_validate!(input)

        # `validate(input)` then `to_h`, in one pass:
        # the Hash `to_h` would give (Symbol keys, nested values dumped by their declared classes),
        # or the same {Failure} `validate` returns. No instance is built when the engine has its own
        # (codegen does), and the Hash may hold the input's own Strings, Arrays and Hashes, where
        # `validate` stores frozen copies and `to_h` new lists: dump it, don't keep it.
        # @param input [Hash] keys in the configured style (`keys:`)
        # @return [Hash{Symbol => Object}, Failure]
        def validate_to_h(input) = __model_compile!.__model_validate_to_h(input)

        # Validates an application object: an ORM row, a Struct, any object with a public reader per field,
        # or a Hash with Symbol or String keys. Nested objects and lists of them are read the same way (see
        # {Attributes}); the checks, coercions and errors are `validate`'s. An instance of the class is
        # returned as it is.
        # @param input [Object]
        # @return [self, Failure]
        def validate_attributes(input) = __model_compile!.__model_validate_attributes(input)

        # `validate_attributes(input)` then `to_h`, in one pass, as {#validate_to_h} is.
        # @param input [Object]
        # @return [Hash{Symbol => Object}, Failure]
        def validate_attributes_to_h(input) = __model_compile!.__model_validate_attributes_to_h(input)

        # Parses `source` with JSON.parse and validates the document (see {JSONInput}): the result of
        # `validate(JSON.parse(source))`, without the checks JSON.parse's plain output never needs.
        # A source that is not a String is a `json_type` Failure, one that is not JSON a `json_invalid` one;
        # nothing raises.
        # @param source [String]
        # @return [self, Failure]
        def validate_json(source) = __model_compile!.__model_validate_json(source)

        # @param source [String]
        # @return [self]
        # @raise [ValidationError]
        def validate_json!(source) = __model_compile!.__model_validate_json!(source)

        # `User.new(id: 1, name: "Ada")`: validates the keywords (symbol keys, whatever `keys:` is).
        # @return [self]
        # @raise [ValidationError]
        def new(**fields) = __model_compile!.__model_new(**fields)

        # @api private
        def __model_validate(input) = __model_compile!.__model_validate(input)
        # @api private
        def __model_validate!(input) = __model_compile!.__model_validate!(input)
        # @api private
        def __model_validate_to_h(input) = __model_compile!.__model_validate_to_h(input)
        # @api private
        def __model_validate_attributes(input) = __model_compile!.__model_validate_attributes(input)
        # @api private
        def __model_validate_attributes_to_h(input) = __model_compile!.__model_validate_attributes_to_h(input)
        # @api private
        def __model_validate_json(source) = __model_compile!.__model_validate_json(source)
        # @api private
        def __model_validate_json!(source) = __model_compile!.__model_validate_json!(source)
        # @api private
        def __model_new(**fields) = __model_compile!.__model_new(**fields)

        # @api private
        def __model_validate_str(input) = __model_compile!.__model_validate_str(input)
        # @api private
        def __model_validate_sym(input) = __model_compile!.__model_validate_sym(input)
        # @api private
        # What `__model_validate_json` calls: the validator of the class's key style.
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
        # @api private
        # @param dto [InstanceMethods] an instance of this class or of a subclass
        # @return [Hash{String => Object}] the same fields under their names outside Ruby (see {InstanceMethods#to_wire})
        def __model_to_wire(dto) = __model_compile!.__model_to_wire(dto)
      end

      class << self
        # @param klass [Class]
        # @return [void]
        def register(klass)
          REGISTRY[klass] = klass
        end

        # Gives a subclass its own copy of the stubs. An entry point its parent has itself is inherited.
        # @param klass [Class]
        # @return [void]
        def install_stubs(klass)
          stubs = Stubs.dup
          ENTRY_POINTS.each { |name| inherit(stubs, klass.superclass, name) if own?(klass.superclass, name) }
          klass.singleton_class.include(stubs)
        end

        # Gives the class these entry points, leaving out those it has itself. An alias copies the method it
        # names, so this is called again when a `__model_*` method is replaced ({.rebind}).
        # @param klass [Class]
        # @param names [Array<Symbol>] of {ENTRY_POINTS}
        # @return [void]
        def bind_entry_points(klass, names = ENTRY_POINTS)
          names.each { |name| klass.singleton_class.alias_method(name, :"__model_#{name}") unless own?(klass, name) }
        end

        # Whether `name` is the class's own: defined on it, on a parent, or in a module one of them extends,
        # so neither a stub nor another name of a `__model_*` method. A class that made it private, or
        # undefined it, has decided too.
        # @param klass [Class]
        # @param name [Symbol] one of {ENTRY_POINTS}
        # @return [Boolean]
        def own?(klass, name)
          return true unless klass.singleton_class.public_method_defined?(name)

          method = klass.singleton_class.instance_method(name)
          !method.original_name.start_with?("__model_") && method.source_location != Stubs.instance_method(name).source_location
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

        # For an engine that generates methods after compiling, on their first call: points the other names of
        # the methods it has just replaced at the new ones.
        # @api private
        # @param klass [Class] a compiled class
        # @param replaced [Array<Symbol>] `__model_*` methods
        # @return [void]
        def rebind(klass, replaced)
          to_h = :"__model_validate_to_h_#{KEY_STYLES.fetch(klass.schema[:config][:keys])}"
          klass.singleton_class.alias_method(:__model_validate_to_h, to_h) if replaced.include?(to_h)
          bind_entry_points(klass, ENTRY_POINTS.select { |name| replaced.include?(name == :validate_to_h ? to_h : :"__model_#{name}") })
        end

        # Compiles `klass` with everything `validate_to_h` runs, in it and in every class nested in it,
        # where the engine would generate that on its first call: for an app that must not compile at
        # request time.
        # @param klass [Class]
        # @param style [Symbol] the key style read: a nested class is read in the outer one's
        # @return [Class] klass
        def compile_to_h(klass, style = klass.schema[:config][:keys], seen = {}.compare_by_identity)
          return klass if seen.key?(klass)

          seen[klass] = true
          engine = Engine.fetch(Engine.resolve(compile(klass)))
          engine.install_to_h(klass, style) if engine.respond_to?(:install_to_h)
          IR.nested(klass.schema).each { |nested| compile_to_h(nested, style, seen) }
          klass
        end

        # The same for `validate_attributes` and `validate_attributes_to_h`, or for
        # `validate_attributes_to_wire` in a casing.
        # @param klass [Class]
        # @param casing [Symbol, nil] one of {Casing::RENAMING}, installed on the class
        # @return [Class] klass
        def compile_attributes(klass, casing = nil, seen = {}.compare_by_identity)
          return klass if seen.key?(klass)

          seen[klass] = true
          install_attributes(Engine.fetch(Engine.resolve(compile(klass))), klass, casing)
          IR.nested(klass.schema).each { |nested| compile_attributes(nested, casing, seen) }
          klass
        end

        # Compiles `klass` with the validators of both key styles, where the engine would generate the
        # one the class does not declare on its first call.
        # @param klass [Class]
        # @return [Class] klass
        def compile_keys(klass)
          engine = Engine.fetch(Engine.resolve(compile(klass)))
          KEY_STYLES.each_key { |style| engine.install_keys(klass, style) } if engine.respond_to?(:install_keys)
          JSONReader.install(klass)
          klass
        end

        private

        # Makes a subclass's stub call its parent's own method, for as long as there is one: a test double on
        # the parent is gone after its test, and the subclass may have been loaded during it.
        def inherit(stubs, parent, name)
          stubs.remove_method(name)
          return unless parent.singleton_class.public_method_defined?(name) # private or undefined for the subclass too

          stubs.define_method(name) do |*args, **fields, &block|
            Compilation.own?(parent, name) ? super(*args, **fields, &block) : __model_compile!.__send__(:"__model_#{name}", *args, **fields)
          end
        end

        # An engine without methods of its own for attributes reads them with the validators of String keys.
        def install_attributes(engine, klass, casing)
          if engine.respond_to?(:install_attributes) then engine.install_attributes(klass, casing)
          elsif casing then engine.install_wire(klass, casing) if engine.respond_to?(:install_wire)
          elsif engine.respond_to?(:install_to_h) then engine.install_to_h(klass, :string)
          end
        end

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
          IR.nested(ir, members: true).each { |nested| compile(nested) }
          # Read by `__model_validate_json`.
          klass.instance_variable_set(:@__model_symbolize, ir[:config][:keys] == :symbol)
          Shared.install(klass, ir)
          engine.install(klass, ir)
          Engine.check_installed!(name, klass)
          bind_key_style(klass, ir[:config][:keys])
          JSONReader.install_stub(klass) if Model.json_reader
          klass.instance_variable_set(:@__model_schema, ir)
          bind_entry_points(klass)
          klass.instance_variable_set(:@__model_compiled, true)
        end

        # The methods that read the class's key style.
        def bind_key_style(klass, keys)
          %w[validate json validate_to_h].each do |name|
            klass.singleton_class.alias_method(:"__model_#{name}", :"__model_#{name}_#{KEY_STYLES.fetch(keys)}")
          end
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

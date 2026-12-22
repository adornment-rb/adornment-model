# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # The codegen engine's compiler: compiles one DTO class's {IR} (and nothing else) into
        # generated Ruby source, and evaluates it on the class, one {Part} at a time:
        #
        # - `__model_validate_str(input)` and `__model_validate_sym(input)`: one flat method per key style,
        #   the instance or a {Failure};
        # - `__model_json_str(input)` and `__model_json_sym(input)`: the same for what JSON.parse returned
        #   ({JSONInput}): no entry guard, no subclass copies, nested objects through their own
        #   `__model_json_*`;
        # - `__model_validate_to_h_str(input)` and `__model_validate_to_h_sym(input)`: `validate` and
        #   `to_h` in one pass (`validate_to_h`): the same checks and Failures, but valid input becomes
        #   the dumped Hash directly, with no instance, nested objects through their own
        #   `__model_validate_to_h_*`, and no frozen copies of Strings or lists (the Hash may hold the
        #   input's own; see {Dump} for the fields that still build instances);
        # - the same for a casing ({Casing}): `__model_validate_str_camel`, `__model_json_str_camel`, and
        #   `__model_validate_to_wire_camel`, `validate` and the casing's `to_wire` in one pass;
        # - `__model_validate_attributes(input)`, `__model_validate_attributes_to_h(input)` and, for a casing,
        #   `__model_validate_attributes_to_wire_camel`: the same three results, each field read from an
        #   application object ({Attributes}).
        #
        # {.install} generates the two methods of the class's own key style. The rest are generated on
        # their first call ({.generate}): few classes use both key styles or dump this way, and
        # generating everything for each class took about 1.7 times as long.
        #
        # The first four are the engine's {Engine::REQUIRED} methods; the instance is built with the
        # shared `__model_init` ({Shared::Initializer}), and every other method is the model's.
        #
        # {Writer} writes a part's source, with one emitter per type (emitters/). This class says what
        # is written for a class, checks the source, and installs it with its {Table}.
        #
        # What may be printed into the source (see docs/codegen-proposal.md, "Codegen safety"):
        # field names checked against {Attach::NAME} (again here; also as the key literals `"id"` and
        # `:id`, and as the reader `input.id`), indexes, finite Integer/Float literals from {Literal.emit}, and fragments of this
        # gem's own frozen tables. Every other value (keys, paths, issues, sets, regexps, defaults,
        # coercers) sits in the part's {Table}, referenced as `MODEL_T[index]`. {Compiler.safe_source?}
        # rejects any source with a quote other than a declared field's key literal. The source of the
        # class's own key style is kept in `__model_source`; its line numbers are the backtrace's.
        # @api private
        class Compiler
          # This gem's own objects, referred to by fixed names. They and the tables are private
          # constants of the DTO class itself (constants on its singleton class, read from a
          # `class << self` body, measured ~25% slower under YJIT): DTO classes reserve names starting
          # with `MODEL_`.
          SHARED = { MODEL_INVALID: INVALID, MODEL_FAILURE: Failure,
                     MODEL_EXTRA: Extra, MODEL_NESTED: Nested, MODEL_INPUT: Input, MODEL_TEXT: Text,
                     MODEL_VALIDATORS: Validators, MODEL_CUSTOM_ERROR: CustomError, MODEL_FROZEN: Frozen, MODEL_MAP: Model::Map, MODEL_LIST: Model::List,
                     MODEL_TEMPORAL: Temporal, MODEL_CASING: Casing, MODEL_ATTRIBUTES: Attributes, MODEL_UNSET: Unset }.freeze
          # What a quote, a backquote, a percent literal or a heredoc looks like.
          LITERAL = /["'`]|%[qQwWiIrsx]?[^\w\s]|<<[~-]?\w/

          class << self
            # The final guard on generated source. A quote, backquote, percent literal or heredoc would
            # mean a value was printed. The only quotes allowed are the fields' key literals
            # ({FieldEmitter}), in their only three places, for the class's own field names:
            #
            #   input["<name>"]        input.key?("<name>")        input.fetch("<name>", unset)
            #
            # with `<name>` one of `names` (each already checked against {Attach::NAME}, and again
            # here). A casing's dump (`validate_to_wire`) also prints the keys it writes, only as the
            # keys of its result Hash, `{ "<key>" => v<index>, ... }`, each one of `written`. Those
            # exact occurrences are removed; any quote left fails.
            # @api private
            # @param source [String]
            # @param names [Array<String>] the declared field names and keys
            # @param written [Array<String>] the keys a casing's dump writes
            # @return [Boolean]
            def safe_source?(source, names, written = [])
              return false unless (names + written).all? { |name| Field::KEY.match?(name) }

              unless names.empty?
                quoted = Regexp.union(names.map { |name| "\"#{name}\"" })
                source = source.gsub(/(?<=\binput\[)#{quoted}(?=\])|(?<=\binput\.key\?\()#{quoted}(?=\))|(?<=\binput\.fetch\()#{quoted}(?=, unset\))/, "")
              end
              unless written.empty?
                quoted = Regexp.union(written.map { |name| "\"#{name}\"" })
                source = source.gsub(/(?<=\{ |, )#{quoted}(?= => v\d+[,} ])/, "")
              end
              !LITERAL.match?(source)
            end
          end

          class << self
            # Generates the validators of `klass`'s own key style, and the stubs of the rest.
            # @param klass [Class]
            # @param ir [Hash] the class's {IR}
            # @return [void]
            def install(klass, ir)
              own = Part.keys(ir[:config][:keys])
              klass.instance_variable_set(:@__model_source, new(klass, ir, own).install(SHARED))
              install_stubs(klass, ir, %i[str sym to_h_str to_h_sym attributes attributes_to_h] - [own.name])
            end

            # Generates a casing's validators, and the stub of its dump.
            # @param klass [Class] a compiled class of this engine
            # @param ir [Hash] its IR in the casing ({Casing.ir})
            # @param casing [Symbol]
            # @return [void]
            def install_casing(klass, ir, casing)
              new(klass, ir, Part.fetch(:"casing_#{casing}")).install
              install_stubs(klass, ir, [:"wire_#{casing}", :"attributes_wire_#{casing}"])
            end

            # Generates a part unless it is generated already: on the first call of one of its methods
            # (their stubs, {Part#stubs}), under the compilation lock.
            # @param klass [Class] a compiled class of this engine
            # @param name [Symbol] a {Part}'s name
            # @return [Class] klass
            def generate(klass, name)
              Compilation::LOCK.synchronize do
                new(klass, klass.schema, Part.fetch(name)).install unless generated(klass).key?(name)
              end
              klass
            end

            # @param klass [Class]
            # @return [Hash{Symbol => String}] the source of every part generated so far, by its name
            def generated(klass) = klass.instance_variable_get(:@__model_parts) || {}.freeze

            private

            def install_stubs(klass, ir, names)
              parts = names.map { |name| Part.fetch(name) }
              evaluate(klass, parts.map { |part| part.stubs(ir[:recursive]) }.join, parts, "stubs")
            end
          end

          # Evaluates `source` on the class, in place of the methods it had under the parts' names. Each is
          # aliased to itself first: `ruby -w` then does not warn that it is replaced.
          #
          # Not inside `class << self`: generated code is nested where it is evaluated, and Ruby caches
          # no constant for all callers below a singleton class (measured 12-18% slower under YJIT).
          # @api private
          # @param title [String, nil] what backtraces call the source, after the class's name
          # @return [void]
          def self.evaluate(klass, source, parts, title)
            singleton = klass.singleton_class
            parts.each { |part| part.validators.each_key { |name| singleton.alias_method(name, name) if singleton.method_defined?(name, false) } }
            klass.class_eval(source, ["(adornment-model) #{Shared.label(klass)}", title].compact.join(" "), 1)
          end

          # @param klass [Class] (or a {ValueCompiler}'s Module)
          # @param ir [Hash] the class's {IR}; in the casing ({Casing.ir}) for a casing's validators
          # @param part [Part] what to generate
          def initialize(klass, ir, part)
            @klass = klass
            @ir = ir
            @part = part
          end

          # Writes the part's source, checks it, and evaluates it on the class with its table.
          # @param constants [Hash{Symbol => Object}] constants to set with the table
          # @return [String] the source, frozen
          def install(constants = {})
            writer = write
            source = writer.to_s.freeze
            check_source!(source, plans.flat_map { |plan| @part.attributes? ? plan.keys : [plan.key] }, @part.wire? ? plans.map { |plan| Casing.key(@klass, plan.field, @part.casing) } : [])
            install_constants(constants.merge(@part.table => writer.table.to_a))
            # The class's own key style has the class's plain name in backtraces: its lines are `__model_source`'s.
            own = @part.equal?(Part.keys(@ir[:config][:keys]))
            Compiler.evaluate(@klass, source, [@part], (@part.title unless own))
            @klass.instance_variable_set(:@__model_parts, Compiler.generated(@klass).merge(@part.name => source).freeze)
            Compilation.rebind(@klass, @part.validators.keys) if @klass.model_compiled? # their other names still are the stubs, which take the lock
            source
          end

          # @return [String] the part's whole source, not installed
          def render = write.to_s

          private

          # Writes the part's methods.
          # @return [Writer]
          def write
            writer = Writer.new(@part, @ir)
            writer.header("mode: #{@ir[:config][:mode]}, extra: #{@ir[:config][:extra]}, keys: #{@ir[:config][:keys]}")
            methods = MethodEmitter.new(writer, @klass, plans)
            @part.validators.each do |name, trusted|
              methods.emit(EntryPoint.new(name: name, trusted: trusted, dump: @part.dump?))
              writer.line
            end
            writer
          end

          # The class's fields. Their names and keys are printed into the source, so they are checked here once more.
          def plans
            @plans ||= @ir[:fields].each_with_index.map do |field, index|
              plan = Plan.new(index: index, field: field)
              odd = [(plan.name unless Attach::NAME.match?(plan.name)), (plan.key unless Field::KEY.match?(plan.key))].compact.first
              raise DefinitionError, "#{label}: field name #{odd.inspect} is not an identifier" if odd

              plan
            end
          end

          def check_source!(source, names, written = [])
            return if Compiler.safe_source?(source, names, written)

            raise DefinitionError, "#{label}: internal error: generated source failed the safety check"
          end

          def install_constants(constants)
            taken = constants.keys.select { |name| @klass.const_defined?(name, false) }
            raise DefinitionError, "#{label} defines #{taken.join(', ')}; DTO classes reserve constants starting with MODEL_" unless taken.empty?

            constants.each { |name, value| @klass.const_set(name, value) }
            @klass.send(:private_constant, *constants.keys)
          end

          # The class's name for messages and the backtrace file label, never for the source: Module's
          # own `name`, since a class may override `name` and `inspect`.
          def label = MODULE_NAME.bind_call(@klass) || "anonymous DTO class"

          MODULE_NAME = Module.instance_method(:name)
          private_constant :MODULE_NAME
        end
      end
    end
  end
end

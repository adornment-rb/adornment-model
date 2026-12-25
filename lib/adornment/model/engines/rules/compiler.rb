# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Rules
        # Writes one method of a class ({Entry}). It reads each key; a value that a line of Ruby can tell is
        # valid ({FastCheck}) is kept, any other goes to the field's {Rule}:
        #
        #   def self.__model_validate_str(input)
        #     ...
        #     v_id = hash["id"]
        #     if (v_id ? false : v_id.nil?) && !hash.key?("id")
        #       errors = MODEL_VALIDATE_STR_MISSING[0].add_to(errors)
        #     elsif !(::Integer === v_id && v_id > 0)
        #       v_id = MODEL_VALIDATE_STR[0].apply(v_id, 0)
        #       errors = v_id.add_to(errors) if MODEL_REJECTED === v_id
        #     end
        #     ...
        #     return MODEL_FAILURE.new(errors, input, self, :string) if errors
        #     allocate.__model_init(v_id, ...)
        #   end
        #
        # What a type demands (coercion, constraints, errors, nesting) is in its rule; the method only saves calls.
        # All that is printed into it: field names and keys, checked against {Attach::NAME} and {Field::KEY}, and
        # finite numbers ({Codegen::Literal}). Everything else is in the class's constants. (`v_id ? false : ...`:
        # only nil and false can be nil, and asking them runs no method of the input's.)
        #
        # Where a constant is read, and `missing` counted, matters to YJIT: see {Codegen::Emitter}. `depth = 0`
        # is such a line too, so only a recursive class's method has it.
        # @api private
        class Compiler
          CONSTANTS = { MODEL_FAILURE: Failure, MODEL_REJECTED: Rejected, MODEL_INPUT: Input, MODEL_EXTRA: Extra, MODEL_TEXT: Text,
                        MODEL_RULES: Rules, MODEL_TO_H: Serializer::TO_H }.freeze

          class << self
            # @param klass [Class]
            # @param ir [Hash] its {IR}, in the casing for a casing's method ({Casing.ir})
            # @param entries [Array<Entry>]
            # @return [Array<String>] the methods' sources
            def define(klass, ir, entries)
              rejections = {} # the errors of the methods generated together are the same objects
              entries.map { |entry| new(klass, ir, entry, rejections).define }
            end

            # @param klass [Class]
            # @return [Hash{Symbol => String}] the source of every method generated so far, by its name
            def generated(klass) = klass.instance_variable_get(:@__model_parts) || {}.freeze
          end

          # Evaluates `source`, which defines the methods `names`, on the class.
          #
          # Not inside `class << self`: generated code is nested where it is evaluated, and Ruby caches no
          # constant for all callers below a singleton class (measured 10-20% slower under YJIT).
          def self.evaluate(klass, source, names, title)
            singleton = klass.singleton_class
            # Aliased to itself first, a method is replaced without a warning of `ruby -w`.
            names.each { |name| singleton.alias_method(name, name) if singleton.method_defined?(name, false) }
            klass.class_eval(source, "(adornment-model) #{Shared.label(klass)} #{title}", 1)
          end

          def initialize(klass, ir, entry, rejections = {})
            @klass = klass
            @ir = ir
            @entry = entry
            @fields = ir[:fields]
            @table = entry.table
            @context = Context.new(klass: klass, config: ir[:config], recursive: ir[:recursive], entry: entry, rejections: rejections)
          end

          def define
            text = source.freeze # first: it checks the names, and nothing is set yet
            install_constants
            Compiler.evaluate(@klass, text, [@entry.name], @entry.name)
            @klass.instance_variable_set(:@__model_parts, Compiler.generated(@klass).merge(@entry.name => text).freeze)
            text
          end

          def source
            <<~RUBY.gsub(/^ *\n/, "")
              # frozen_string_literal: true
              def self.#{@entry.name}(input#{', depth = 0' if @ir[:recursive]})
                #{"return #{own_instance} if self === input" if @entry.attributes}
                #{"return #{@table}_DEPTH if depth > #{max_depth}" if @ir[:recursive]}
                return MODEL_FAILURE.new(#{@table}_ROOT, input, self, :#{@entry.keys}) unless ::Hash === input#{' || !::Adornment::Model::Attributes.value?(input)' if @entry.attributes}
                #{@entry.attributes ? object_or_hash : plain_hash}
                errors = nil
                #{'missing = 0' if forbid?}
              #{@fields.each_with_index.map { |field, index| read(field, index) }.join}
                #{"errors = MODEL_EXTRA.forbid(hash, #{@table}_KEYS, errors) if hash.size + missing != #{@fields.size}" if forbid?}
                return MODEL_FAILURE.new(errors, input, self, :#{@entry.keys}) if errors
                #{result}
              end
            RUBY
          end

          private

          # Only a plain Hash is read directly: no subclass, default or identity comparison. The JSON parser's are.
          def plain_hash
            return "hash = input" if @entry.json

            <<~RUBY.chomp.gsub("\n", "\n  ")
              exact = ::Hash
              plain = input.instance_of?(exact) && ((dflt = input.default) ? false : dflt.nil?) && (input.default_proc ? false : true) && !input.compare_by_identity?
              hash = plain ? input : MODEL_INPUT.plain(input)
            RUBY
          end

          # (`unset` is a local variable: a constant in a line that first runs after YJIT compiled the method made
          # Hashes given after objects slow.)
          def object_or_hash = "hash = input if ::Hash === input\n  unset = ::Adornment::Model::Unset"

          # What `validate_attributes` gives for an instance of the class.
          def own_instance = @entry.dump? ? "#{@entry.output.method_name}(input)" : "input"

          def read(field, index)
            var = var(field)
            check = check(field, index)
            value, missing = @entry.attributes ? attribute(field, var) : keyed(field, var)
            <<~RUBY.gsub(/^(?=.)/, "  ")
              #{value}
              if #{missing}
                #{missing(field, var, "#{@table}_MISSING[#{index}]")}
                #{'missing += 1' if forbid?}
              #{check ? "elsif !(#{check})" : 'else'}
                #{var} = #{@table}[#{index}].apply(#{var}, #{@ir[:recursive] ? 'depth' : 0})
                errors = #{var}.add_to(errors) if MODEL_REJECTED === #{var}
              #{pattern(field, index) if check}
              #{copy(field) if check}
              end
            RUBY
          end

          # @return [Array(String, String)] the code that looks the field up by its key, and the condition that tells
          #   whether the key is missing
          def keyed(field, var)
            key = @entry.symbols ? ":#{name(field)}" : key(@entry.key(field))
            ["#{var} = hash[#{key}]", "(#{var} ? false : #{var}.nil?) && !hash.key?(#{key})"]
          end

          # @return [Array(String, String)] the same for an application object or a Hash, as {Attributes} says
          def attribute(field, var)
            name = name(field)
            keys = [key(@entry.key(field)), "\"#{name}\""].uniq
            [["#{var} = hash ? hash.fetch(:#{name}, unset) : (input.respond_to?(:#{name}) ? input.#{name} : unset)",
              *keys.map { |key| "#{var} = hash.fetch(#{key}, unset) if hash && unset.equal?(#{var})" }].join("\n"),
             "unset.equal?(#{var})"]
          end

          def missing(field, var, given)
            if Fields.called?(field, @context) then "#{var} = #{given}.call"
            elsif field.key?(:default) then "#{var} = #{given}"
            else "errors = #{given}.add_to(errors)"
            end
          end

          def check(field, index)
            return if field[:validators] || (@entry.dump? && Dumped.needed?(field, @entry))

            type = field[:type]
            FastCheck.new(@context).of({ **type, constraints: type[:constraints].except(:pattern) }, var(field), "#{@table}[#{index}]")
          end

          # After the {FastCheck} of a field with a pattern: the only match of the text.
          def pattern(field, index)
            return unless field[:type][:constraints].key?(:pattern)

            "elsif (refused = #{@table}[#{index}].mismatch(#{var(field)}))\n  errors = refused.add_to(errors)"
          end

          # What the {FastCheck} accepted is still the caller's. It is copied here, not when all fields are read:
          # a default factory, a custom validator or a nested class's may change the caller's objects before that.
          def copy(field)
            var = var(field)
            stored = FastCheck.stored(field[:type], var)
            "else\n  #{var} = #{stored}" unless stored == var || @entry.dump?
          end

          def result
            return "allocate.__model_init(#{@fields.map { |field| var(field) }.join(', ')})" unless @entry.dump?

            hash = "{ #{@fields.map { |field| "#{written_key(field)} #{var(field)}" }.join(', ')} }"
            @fields.any? { |field| Unset.equal?(field[:default]) } ? "MODEL_TO_H.given(#{hash})" : hash
          end

          def written_key(field) = @entry.wire? ? "#{key(Casing.key(@klass, field, @entry.output.casing))} =>" : "#{name(field)}:"
          def var(field) = "v_#{name(field)}"

          def name(field)
            name = field[:name].name
            Attach::NAME.match?(name) ? name : raise(DefinitionError, "#{Shared.label(@klass)}: field name #{name.inspect} is not an identifier")
          end

          def key(key)
            Field::KEY.match?(key) ? "\"#{key}\"" : raise(DefinitionError, "#{Shared.label(@klass)}: field name #{key.inspect} is not an identifier")
          end

          # (Of an application object, only the declared fields are read.)
          def forbid? = @ir[:config][:extra] == :forbid && !@entry.attributes
          def max_depth = @ir[:config][:max_depth]

          # What the source refers to, as private constants of the class.
          def install_constants
            constants = { @table => @fields.map { |field| Fields.rule(field, @context) }.freeze,
                          "#{@table}_MISSING": @fields.map { |field| Fields.missing(field, @context) }.freeze,
                          "#{@table}_ROOT": Failure.root(@klass) }
            constants[:"#{@table}_KEYS"] = Set.new(@fields.map { |field| @entry.key(field) }).freeze if forbid?
            constants[:"#{@table}_DEPTH"] = Failure.new([Error.of([].freeze, :depth_exceeded, { max_depth: max_depth }.freeze)]) if @ir[:recursive]
            constants = CONSTANTS.merge(constants) if Compiler.generated(@klass).empty?
            taken = constants.keys.select { |name| @klass.const_defined?(name, false) }
            raise DefinitionError, "#{Shared.label(@klass)} defines #{taken.join(', ')}; DTO classes reserve constants starting with MODEL_" unless taken.empty?

            constants.each { |name, value| @klass.const_set(name, value) }
            @klass.send(:private_constant, *constants.keys)
          end
        end

        class << self
          # @param list [Array] scalars
          # @return [Array] a frozen list of frozen values: the same one when it is that already
          def frozen_list(list)
            return list if list.frozen? && list.all?(&:frozen?)

            list.map { |item| item.frozen? ? item : item.dup.freeze }.freeze
          end

          # @param map [Hash] scalars
          # @return [Hash] the same for a map: a plain Hash
          def frozen_map(map)
            return map if Map.reusable?(map) && map.each_value { |item| break unless item.frozen? }

            map.transform_values { |item| item.frozen? ? item : item.dup.freeze }.freeze
          end
        end
      end
    end
  end
end

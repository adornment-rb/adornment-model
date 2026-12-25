# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      # What each type demands of a value is written in a plain Ruby class ({Rule}); each model class gets a
      # short generated method that hands its keys to such rules ({Compiler}).
      #
      # | file            | what it holds                                                          |
      # |-----------------|------------------------------------------------------------------------|
      # | `rule.rb`       | {Rule}, {Rejected} (a refused value), custom validators, dumped values |
      # | `scalars.rb`    | the rule of each scalar type: its coercion, constraints and errors     |
      # | `containers.rb` | the rules of nested classes, lists and maps                            |
      # | `fields.rb`     | the rule of each field of a class, and what a missing key gives        |
      # | `entry.rb`      | the methods a class gets                                               |
      # | `compiler.rb`   | the source of such a method                                            |
      # | `fast_check.rb` | the condition in it that spares valid values the call of their rule    |
      module Rules
        module Engine
          SUPPORTS = IR::FEATURES

          class << self
            # Generates the validators of the class's own key style; the rest wait for their first call.
            # @param klass [Class]
            # @param ir [Hash] the class's {IR}
            # @return [void]
            def install(klass, ir)
              own, other = ir[:config][:keys] == :string ? %w[str sym] : %w[sym str]
              klass.instance_variable_set(:@__model_source, define(klass, ir, :"__model_validate_#{own}", :"__model_json_#{own}").first)
              wait(klass, ir, :"__model_validate_#{other}", :"__model_json_#{other}", :__model_validate_to_h_str, :__model_validate_to_h_sym,
                   :__model_validate_attributes, :__model_validate_attributes_to_h)
            end

            # Generates the validators of a key style now instead of on their first call.
            # @param style [Symbol] `:string` or `:symbol`
            def install_keys(klass, style)
              suffix = Compilation::KEY_STYLES.fetch(style)
              generate(klass, :"__model_validate_#{suffix}", :"__model_json_#{suffix}")
            end

            # The same for `validate_to_h`, with the validators it uses for the fields it cannot read directly.
            # @param style [Symbol] `:string` or `:symbol`
            def install_to_h(klass, style)
              install_keys(klass, style)
              generate(klass, :"__model_validate_to_h_#{Compilation::KEY_STYLES.fetch(style)}")
            end

            # The same for what reads application objects: `validate_attributes`, which the others use for the
            # fields they cannot read directly, and `validate_attributes_to_h` or a casing's `_to_wire`.
            # @param casing [Symbol, nil] one compiled on the class
            def install_attributes(klass, casing)
              generate(klass, :__model_validate_attributes, casing ? :"__model_validate_attributes_to_wire_#{casing}" : :__model_validate_attributes_to_h)
            end

            # Compiles a casing ({Casing}) on the class: its validators now, the rest on their first call.
            # @param ir [Hash] the class's IR in the casing ({Casing.ir})
            def install_casing(klass, ir, casing)
              define(klass, ir, :"__model_validate_str_#{casing}", :"__model_json_str_#{casing}")
              wait(klass, ir, :"__model_validate_to_wire_#{casing}", :"__model_validate_attributes_to_wire_#{casing}")
            end

            # Generates a casing's `validate_to_wire` now instead of on its first call.
            def install_wire(klass, casing) = generate(klass, :"__model_validate_to_wire_#{casing}")

            # @return [Module] what validates one value ({ValueValidator})
            def value_validator(node, config, casing, json: false) = ValueValidator.build(node, config, casing, json)

            # Generates methods unless they are generated already: on the first call of one (its stub, {#wait}).
            # @api private
            # @return [Class] klass
            def generate(klass, *names)
              Compilation::LOCK.synchronize do
                names -= Compiler.generated(klass).keys
                define(klass, klass.schema, *names)
                Compilation.rebind(klass, names) # their other names still are the stubs
              end
              klass
            end

            private

            def define(klass, ir, *names) = Compiler.define(klass, ir, names.map { |name| Entry.fetch(name) })

            def wait(klass, ir, *names)
              params, args = ir[:recursive] ? ["input, depth = 0", "input, depth"] : %w[input input]
              stubs = names.map do |name|
                "def self.#{name}(#{params}) = ::Adornment::Model::Engines::Rules::Engine.generate(self, :#{name}).#{name}(#{args})\n"
              end
              Compiler.evaluate(klass, stubs.join, names, "stubs")
            end
          end
        end

        # Validates one value outside any class.
        module ValueValidator
          # @return [Module] with the method `validate(value)`
          def self.build(node, config, casing, json)
            entry = Entry.fetch(:"__model_#{json ? 'json' : 'validate'}_str#{"_#{casing}" unless casing == :declared}")
            context = Context.new(klass: nil, config: config, recursive: false, entry: entry)
            check = FastCheck.new(context).of(node, "v", "MODEL_RULE")
            validator = Module.new
            Compiler::CONSTANTS.merge(MODEL_RULE: Rule.build(node, EMPTY_PATH, context), MODEL_NODE: node).each { |name, value| validator.const_set(name, value) }
            validator.class_eval(<<~RUBY, "(adornment-model) one #{node[:kind]}", 1)
              def self.validate(v)
                given = v
                #{"return #{FastCheck.stored(node, 'v')} if #{check}" if check}
                value = MODEL_RULE.apply(v, 0)
                MODEL_REJECTED === value ? MODEL_FAILURE.new(value.add_to(nil), given, MODEL_NODE, :#{entry.keys}) : value
              end
            RUBY
            validator
          end
        end
      end
    end
  end
end

# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      # The reference engine: no generated code. Each class's IR becomes two frozen {Plan}s (one
      # per key style) that one loop ({Interpreter}) walks. Readability over speed; every feature,
      # the same results as the code generator (spec/fuzz/differential_spec.rb).
      module Plain
        module Engine
          # Every IR feature.
          SUPPORTS = IR::FEATURES

          # @param klass [Class]
          # @param ir [Hash] the class's {IR}
          # @return [void]
          def self.install(klass, ir)
            planner = Planner.new(klass, ir)
            klass.instance_variable_set(:@__model_plan_str, planner.plan(:string))
            klass.instance_variable_set(:@__model_plan_sym, planner.plan(:symbol))
            klass.instance_variable_set(:@__model_plan_json_str, planner.plan(:string, json: true))
            klass.instance_variable_set(:@__model_plan_json_sym, planner.plan(:symbol, json: true))
            Entries.instance_methods(false).each { |name| klass.define_singleton_method(name, Entries.instance_method(name)) }
          end

          # @param node [Hash] an IR type node
          # @param config [Hash]
          # @param casing [Symbol]
          # @param json [Boolean] whether the values come from JSON.parse
          # @return [ValueValidator]
          def self.value_validator(node, config, casing, json: false) = ValueValidator.new(node, config, casing, json)

          # A casing's validators: `__model_validate_str_<casing>` and `__model_json_str_<casing>`,
          # through plans of the class's IR in the casing ({Casing.ir}).
          # @param klass [Class]
          # @param ir [Hash] the class's IR in the casing
          # @param casing [Symbol]
          # @return [void]
          def self.install_casing(klass, ir, casing)
            planner = Planner.new(klass, ir, casing: casing)
            plan = planner.plan(:string)
            json = planner.plan(:string, json: true)
            klass.define_singleton_method(:"__model_validate_str_#{casing}") { |input, depth = 0| Interpreter.validate(plan, input, depth) }
            klass.define_singleton_method(:"__model_json_str_#{casing}") { |input, depth = 0| Interpreter.validate(json, input, depth) }
          end
        end

        # The {Engine::REQUIRED} methods: the class's plans through {Interpreter.validate}. What
        # JSON.parse returns goes through its own plans: the same checks, but map keys converted to
        # the key type in both modes (its exact Hashes pass the entry guard as they are).
        module Entries
          def __model_validate_str(input, depth = 0) = Interpreter.validate(@__model_plan_str, input, depth)
          def __model_validate_sym(input, depth = 0) = Interpreter.validate(@__model_plan_sym, input, depth)
          def __model_json_str(input, depth = 0) = Interpreter.validate(@__model_plan_json_str, input, depth)
          def __model_json_sym(input, depth = 0) = Interpreter.validate(@__model_plan_json_sym, input, depth)
        end
      end
    end
  end
end

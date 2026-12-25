# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # The default engine: each class's IR becomes generated Ruby source ({Compiler}), one flat
        # method per entry point, evaluated on the class.
        module Engine
          # Every IR feature.
          SUPPORTS = IR::FEATURES

          # Generates the validators of the class's own key style; the rest wait for their first call.
          # @param klass [Class]
          # @param ir [Hash] the class's {IR}
          # @return [void]
          def self.install(klass, ir) = Compiler.install(klass, ir)

          # Generates the validators of a key style now instead of on their first call.
          # @param klass [Class] a compiled class of this engine
          # @param style [Symbol] `:string` or `:symbol`
          # @return [void]
          def self.install_keys(klass, style) = Compiler.generate(klass, Part.keys(style).name)

          # Generates the class's `validate_to_h` for a key style now instead of on its first call, with
          # the validators it uses for the fields it cannot dump directly.
          # @param klass [Class] a compiled class of this engine
          # @param style [Symbol] `:string` or `:symbol`
          # @return [void]
          def self.install_to_h(klass, style)
            install_keys(klass, style)
            Compiler.generate(klass, Part.to_h_keys(style).name)
          end

          # Generates what reads application objects now instead of on its first call: `validate_attributes`
          # and `validate_attributes_to_h`, or a casing's `validate_attributes_to_wire`.
          # @param klass [Class] a compiled class of this engine, with the casing compiled
          # @param casing [Symbol, nil]
          # @return [void]
          def self.install_attributes(klass, casing)
            Compiler.generate(klass, :attributes)
            Compiler.generate(klass, casing ? :"attributes_wire_#{casing}" : :attributes_to_h)
          end

          # @param node [Hash] an IR type node
          # @param config [Hash]
          # @param casing [Symbol]
          # @param json [Boolean]
          # @return [Module] what validates one value ({ValueCompiler})
          def self.value_validator(node, config, casing, json: false) = ValueCompiler.build(node, config, casing, json)

          # Compiles a casing ({Casing}) on the class: its validators now, its dump on first use.
          # @param klass [Class]
          # @param ir [Hash] the class's IR in the casing ({Casing.ir})
          # @param casing [Symbol]
          # @return [void]
          def self.install_casing(klass, ir, casing) = Compiler.install_casing(klass, ir, casing)

          # Generates a casing's one-pass dump (`validate_to_wire`) now instead of on its first call.
          # @param klass [Class] a class with the casing compiled
          # @param casing [Symbol]
          # @return [void]
          def self.install_wire(klass, casing) = Compiler.generate(klass, :"wire_#{casing}")
        end
      end
    end
  end
end

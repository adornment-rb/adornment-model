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

          # @param klass [Class]
          # @param ir [Hash] the class's {IR}
          # @return [void]
          def self.install(klass, ir) = Compiler.new(klass, ir).install

          # Generates the class's `validate_to_h` methods now instead of on their first call.
          # @param klass [Class] a compiled class of this engine
          # @return [void]
          def self.install_to_h(klass) = Compiler.install_to_h(klass)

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
def self.install_wire(klass, casing) = Compiler.install_wire(klass, casing)
        end
      end
    end
  end
end

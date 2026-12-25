# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # Generates the validator of one value outside any class ({Engine.value_validator}): the code
        # the {Compiler} generates for a map's value, on its own. It is the method `validate(value)` of a
        # Module, which holds the constants the code refers to.
        # @api private
        class ValueCompiler < Compiler
          # @param node [Hash] an IR type node
          # @param config [Hash] a schema's `config:`
          # @param casing [Symbol] one of {Casing::STYLES}
          # @param json [Boolean] whether the values come from JSON.parse
          # @return [Module]
          def self.build(node, config, casing, json) = new(node, config, casing, json).build

          def initialize(node, config, casing, json)
            # The part whose methods nested classes are validated with.
            part = casing == :declared ? Part.keys(:string) : Part.fetch(:"casing_#{casing}")
            super(Module.new, { config: config, recursive: false, fields: [] }, part)
            @node = node
            @json = json
          end

          # @return [Module]
          def build
            writer = write
            source = writer.to_s
            check_source!(source, [])
            install_constants(SHARED.merge(@part.table => writer.table.to_a))
            @klass.class_eval(source, "(adornment-model) one #{@node[:kind]}", 1)
            @klass
          end

          private

          def write
            writer = Writer.new(@part, @ir)
            writer.header("mode: #{@ir[:config][:mode]}")
            writer.line("# #{Comments.type(@node)}")
            ValueMethodEmitter.new(writer).emit(@node, EntryPoint.new(name: @part.validators.key(@json), trusted: @json, dump: false))
            writer
          end
        end
      end
    end
  end
end

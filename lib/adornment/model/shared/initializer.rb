# frozen_string_literal: true

module Adornment
  module Model
    module Shared
      # `__model_init(v0, v1, ...)`, the one way every engine builds an instance: `allocate`, then
      # this. One assignment per field in declaration order, then `freeze` (unless the class is
      # configured `frozen: false`), so every instance of a class has the same shape whichever
      # engine validated it.
      #
      # Generated source: the only text printed into it is field names, each checked against
      # {Attach::NAME}.
      module Initializer
        # @param klass [Class]
        # @param ir [Hash] the class's {IR}
        # @return [String] the source it evaluated on the class
        def self.install(klass, ir)
          source = source(ir)
          klass.class_eval(source, "(adornment-model) #{Shared.label(klass)} __model_init", 1)
          source
        end

        # @param ir [Hash]
        # @return [String]
        def self.source(ir)
          names = Shared.field_names(ir)
          params = names.each_index.map { |i| "v#{i}" }.join(", ")
          assignments = names.each_with_index.map { |name, i| "  @#{name} = v#{i}\n" }.join
          finish = ir[:config][:frozen] == false ? "  self\n" : "  freeze\n"
          "def __model_init(#{params})\n#{assignments}#{finish}end\n"
        end
      end
    end
  end
end

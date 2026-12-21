# frozen_string_literal: true

module Adornment
  module Model
    module Shared
      # The entry points built on an engine's methods, the same for every engine: `validate!`,
      # `validate_json`, `validate_json!` and `new`. Compilation evaluates them on each class in
      # place of its stubs ({Compilation::Stubs}), with `validate` and `__model_json` aliases of
      # the engine's methods for the class's key style (`keys:`). An engine may still define its
      # own: it installs after.
      #
      # Evaluated on each class, not one method copied onto every class (`define_singleton_method`):
      # with one shared method, YJIT ran `new` and the generated methods it calls at about half
      # speed on every class but the first one used (measured: 0.32x of the per-class version on the
      # nested profile). Constants are written in full, so the source means the same on any class.
      #
      # - `validate!(input)`: `validate`, raising {ValidationError} instead of returning a {Failure}.
      # - `validate_json(source)`: parses `source` with JSON.parse and validates the document (see
      #   {JSONInput}): the result of `validate(JSON.parse(source))`, without the checks
      #   JSON.parse's plain output never needs. A source that is not a String is a `json_type`
      #   Failure, one that is not JSON a `json_invalid` one; nothing raises.
      # - `validate_json!(source)`: `validate_json`, raising {ValidationError}.
      # - `new(**fields)`: `User.new(id: 1, name: "Ada")` validates the keywords (symbol keys,
      #   whatever `keys:` is), raising {ValidationError}.
      # - `__model_validate_to_h_str(input)` and `__model_validate_to_h_sym(input)` (behind
      #   {ClassMethods#validate_to_h}): the engine's validate method, then `__model_dump`. An engine
      #   defines its own to skip the instance (codegen does). On a class whose IR is
      #   `recursive: true` they take `(input, depth = 0)`, as the engine's methods do.
      module Validation
        SOURCE = <<~RUBY
          def self.validate!(input)
            result = validate(input)
            raise ::Adornment::Model::ValidationError.new(self, result) if result.instance_of?(::Adornment::Model::Failure)

            result
          end

          def self.validate_json(source)
            input = ::Adornment::Model::JSONInput.parse(source, @__model_symbolize, self)
            return input if input.instance_of?(::Adornment::Model::Failure)

            __model_json(input)
          end

          def self.validate_json!(source)
            result = validate_json(source)
            raise ::Adornment::Model::ValidationError.new(self, result) if result.instance_of?(::Adornment::Model::Failure)

            result
          end

          def self.new(**fields)
            result = __model_validate_sym(fields)
            raise ::Adornment::Model::ValidationError.new(self, result) if result.instance_of?(::Adornment::Model::Failure)

            result
          end
        RUBY

        # `validate` then `to_h`, per key style; `%<params>s` and `%<args>s` add the depth of a
        # recursive class.
        TO_H = <<~RUBY
          def self.__model_validate_to_h_%<suffix>s(%<params>s)
            result = __model_validate_%<suffix>s(%<args>s)
            result.instance_of?(::Adornment::Model::Failure) ? result : __model_dump(result)
          end
        RUBY

        # A casing's `validate` (declared names) then `to_wire`; `%<casing>s` is the casing.
        TO_WIRE = <<~RUBY
          def self.__model_validate_to_wire_%<casing>s(%<params>s)
            result = __model_validate_str(%<args>s)
            result.instance_of?(::Adornment::Model::Failure) ? result : __model_to_wire_%<casing>s(result)
          end
        RUBY

        # `__model_validate_to_wire_<casing>`, behind {Casing::Variant#validate_to_wire}: the
        # engine's validate method (declared names), then the casing's `to_wire`. An engine defines
        # its own to skip the instance (codegen does).
        # @param klass [Class]
        # @param ir [Hash] the class's {IR}
        # @param casing [Symbol] one of {Casing::RENAMING}
        # @return [void]
        def self.install_casing(klass, ir, casing)
          depth = ir[:recursive]
          source = format(TO_WIRE, casing: casing, params: depth ? "input, depth = 0" : "input", args: depth ? "input, depth" : "input")
          klass.class_eval(source, "(adornment-model) #{Shared.label(klass)} validate_to_wire_#{casing}", 1)
        end

        # @param klass [Class]
        # @param ir [Hash] the class's {IR}
        # @return [void]
        def self.install(klass, ir)
          depth = ir[:recursive]
          to_h = %w[str sym].map do |suffix|
            format(TO_H, suffix: suffix, params: depth ? "input, depth = 0" : "input", args: depth ? "input, depth" : "input")
          end
          klass.class_eval([SOURCE, *to_h].join("\n"), "(adornment-model) #{Shared.label(klass)} validation", 1)
        end
      end
    end
  end
end

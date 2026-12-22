# frozen_string_literal: true

module Adornment
  module Model
    module Shared
      # The entry points built on an engine's methods, the same for every engine: `validate!`,
      # `validate_json`, `validate_json!` and `new`, each defined as `__model_<name>` (see
      # {Compilation}). `validate!` and `validate_json!` call the public `validate` and `validate_json`,
      # so a class's own are used. An engine may define its own `__model_*`: it installs after.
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
      # - `validate_attributes(input)` and `validate_attributes_to_h(input)`: the attributes read into a
      #   Hash, then the two methods for String keys ({Attributes}). An engine may define its own here too.
      module Validation
        SOURCE = <<~RUBY
          def self.__model_validate!(input)
            result = validate(input)
            raise ::Adornment::Model::ValidationError.new(self, result) if result.instance_of?(::Adornment::Model::Failure)

            result
          end

          def self.__model_validate_json(source)
            input = ::Adornment::Model::JSONInput.parse(source, @__model_symbolize, self)
            return input if input.instance_of?(::Adornment::Model::Failure)

            __model_json(input)
          end

          def self.__model_validate_json!(source)
            result = validate_json(source)
            raise ::Adornment::Model::ValidationError.new(self, result) if result.instance_of?(::Adornment::Model::Failure)

            result
          end

          def self.__model_new(**fields)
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

        # One of the methods that read attributes: an instance of the class is given back (or dumped) as it
        # is, anything else goes to the validator of String keys as a Hash.
        ATTRIBUTES = <<~RUBY
          def self.%<name>s(%<params>s)
            return %<instance>s if self === input

            ::Adornment::Model::Attributes.validate(self, :%<validator>s, %<args>s)
          end
        RUBY

        # `__model_validate_to_wire_<casing>`, behind {Casing::Variant#validate_to_wire}: the
        # engine's validate method (declared names), then the casing's `to_wire`. An engine defines
        # its own to skip the instance (codegen does). And `__model_validate_attributes_to_wire_<casing>`,
        # the same for attributes.
        # @param klass [Class]
        # @param ir [Hash] the class's {IR}
        # @param casing [Symbol] one of {Casing::RENAMING}
        # @return [void]
        def self.install_casing(klass, ir, casing)
          names = parameters(ir)
          to_wire = format(TO_WIRE, casing: casing, **names)
          attributes = format(ATTRIBUTES, name: "__model_validate_attributes_to_wire_#{casing}", instance: "__model_to_wire_#{casing}(input)",
                                          validator: "__model_validate_to_wire_#{casing}", **names)
          klass.class_eval([to_wire, attributes].join("\n"), "(adornment-model) #{Shared.label(klass)} validate_to_wire_#{casing}", 1)
        end

        # @param klass [Class]
        # @param ir [Hash] the class's {IR}
        # @return [void]
        def self.install(klass, ir)
          names = parameters(ir)
          to_h = %w[str sym].map { |suffix| format(TO_H, suffix: suffix, **names) }
          attributes = [
            format(ATTRIBUTES, name: "__model_validate_attributes", instance: "input", validator: "__model_validate_str", **names),
            format(ATTRIBUTES, name: "__model_validate_attributes_to_h", instance: "__model_dump(input)", validator: "__model_validate_to_h_str", **names)
          ]
          klass.class_eval([SOURCE, *to_h, *attributes].join("\n"), "(adornment-model) #{Shared.label(klass)} validation", 1)
        end

        # What a validator takes, and passes on: a recursive class's also its depth.
        def self.parameters(ir) = ir[:recursive] ? { params: "input, depth = 0", args: "input, depth" } : { params: "input", args: "input" }
        private_class_method :parameters
      end
    end
  end
end

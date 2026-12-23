# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # One part of a class's generated code: the validators the {Compiler} generates together, as
        # one source with one table of values.
        #
        # | part            | what its validators read and return                                     |
        # |-----------------|-------------------------------------------------------------------------|
        # | `str`, `sym`    | String or Symbol keys; the instance                                     |
        # | `to_h_*`        | the same keys; the Hash `to_h` would give, without building an instance |
        # | `casing_camel`  | keys in a casing ({Casing}); the instance                               |
        # | `wire_camel`    | String keys; the Hash the casing's `to_wire` would give                 |
        # | `attributes*`   | an application object ({Attributes}); each of the three results         |
        #
        # Compiling a class generates the part of its own key style (`keys:`), and asking for a casing
        # generates that casing's. Every other part waits for the first call of one of its methods, as
        # most classes never need it: until then a stub stands in for each method ({#stubs}).
        # @api private
        Part = Data.define(:name, :style, :validators, :table, :title, :returns, :casing) do
          # @!attribute [r] name
          #   @return [Symbol] `:str`, `:to_h_sym`, `:wire_camel`, ...
          # @!attribute [r] style
          #   @return [Symbol] the key style read: `:string`, `:symbol` or `:attributes`
          # @!attribute [r] validators
          #   @return [Hash{Symbol => Boolean}] method => whether its input is trusted (what JSON.parse
          #     returned: no entry guard, no subclass copies)
          # @!attribute [r] table
          #   @return [Symbol] the constant of the values its source refers to
          # @!attribute [r] title
          #   @return [String] what backtraces call it, after the class's name
          # @!attribute [r] returns
          #   @return [Symbol] `:instance`, `:to_h` or `:wire`
          # @!attribute [r] casing
          #   @return [Symbol, nil] the casing read, or written by a `:wire` part

          # Whether its validators return a Hash instead of the instance.
          def dump? = returns != :instance
          def wire? = returns == :wire
          # Whether they read an application object ({Attributes}) instead of a Hash of declared keys.
          def attributes? = style == :attributes

          # The casing the input's keys are in, nil for the declared names.
          def input_casing = (casing unless wire?)

          # The validator returning the instance for the same keys: a dump part's, for the fields it
          # cannot dump directly ({Dump#direct?}).
          def instance_validator
            case style
            when :string then :__model_validate_str
            when :symbol then :__model_validate_sym
            when :attributes then :__model_validate_attributes
            end
          end

          # Its methods until they are generated: each generates the part, then calls itself again.
          # @param recursive [Boolean] the class is in a recursive cycle: its methods take a depth
          # @return [String] Ruby source
          def stubs(recursive)
            params, args = recursive ? ["input, depth = 0", "input, depth"] : %w[input input]
            validators.keys.map do |method|
              "def self.#{method}(#{params}) = ::Adornment::Model::Engines::Codegen::Compiler.generate(self, :#{name}).#{method}(#{args})\n"
            end.join
          end
        end

        class Part
          key_styles = [
            new(name: :str, style: :string, table: :MODEL_T, title: "validate", returns: :instance, casing: nil,
                validators: { __model_validate_str: false, __model_json_str: true }.freeze),
            new(name: :sym, style: :symbol, table: :MODEL_T_SYM, title: "validate (Symbol keys)", returns: :instance, casing: nil,
                validators: { __model_validate_sym: false, __model_json_sym: true }.freeze),
            new(name: :to_h_str, style: :string, table: :MODEL_TD, title: "validate_to_h", returns: :to_h, casing: nil,
                validators: { __model_validate_to_h_str: false }.freeze),
            new(name: :to_h_sym, style: :symbol, table: :MODEL_TD_SYM, title: "validate_to_h (Symbol keys)", returns: :to_h, casing: nil,
                validators: { __model_validate_to_h_sym: false }.freeze),
            new(name: :attributes, style: :attributes, table: :MODEL_TA, title: "validate_attributes", returns: :instance, casing: nil,
                validators: { __model_validate_attributes: false }.freeze),
            new(name: :attributes_to_h, style: :attributes, table: :MODEL_TAD, title: "validate_attributes_to_h", returns: :to_h, casing: nil,
                validators: { __model_validate_attributes_to_h: false }.freeze)
          ]
          casings = Casing::RENAMING.flat_map do |casing|
            [
              new(name: :"casing_#{casing}", style: :string, table: :"MODEL_T_#{casing.upcase}", title: "casing #{casing}", returns: :instance, casing: casing,
                  validators: { "__model_validate_str_#{casing}": false, "__model_json_str_#{casing}": true }.freeze),
              new(name: :"wire_#{casing}", style: :string, table: :"MODEL_TW_#{casing.upcase}", title: "validate_to_wire_#{casing}", returns: :wire, casing: casing,
                  validators: { "__model_validate_to_wire_#{casing}": false }.freeze),
              new(name: :"attributes_wire_#{casing}", style: :attributes, table: :"MODEL_TAW_#{casing.upcase}", title: "validate_attributes_to_wire_#{casing}",
                  returns: :wire, casing: casing, validators: { "__model_validate_attributes_to_wire_#{casing}": false }.freeze)
            ]
          end
          # Every part there is, by name.
          ALL = [*key_styles, *casings].to_h { |part| [part.name, part] }.freeze
          private_class_method :new

          class << self
            # @param name [Symbol]
            # @return [Part]
            def fetch(name) = ALL.fetch(name)

            # @param style [Symbol] `:string` or `:symbol`
            # @return [Part] the validators of a key style that return the instance
            def keys(style) = fetch(style == :string ? :str : :sym)

            # @param style [Symbol]
            # @return [Part] the validator of a key style that returns `to_h`'s Hash
            def to_h_keys(style) = fetch(style == :string ? :to_h_str : :to_h_sym)
          end
        end
      end
    end
  end
end

# frozen_string_literal: true

module Adornment
  module Model
    # From a class's declarations to its schema: {Builder} makes the {IR}, {Nodes} the tree of one
    # type, {Keywords} and {Defaults} check what is written beside it, {Unbounded} warns about patterns.
    module Schema
      # Makes a class's schema ({IR}) from its annotations, and checks what only the whole class can
      # tell: inherited readers, two fields with one key, and the validators' methods. What a
      # `Field(...)` says on its own was checked at its line ({Field#initialize}).
      # @api private
      class Builder
        MODULE_NAME = Module.instance_method(:name)
        private_constant :MODULE_NAME

        # @param klass [Class] a Model class
        def initialize(klass)
          @klass = klass
          @config = klass.model_config
          @label = name_of(klass) || "anonymous DTO class"
        end

        # @param warn [Boolean] whether to warn about unbounded patterns
        # @return [Hash] the class's IR, deep-frozen
        # @raise [DefinitionError]
        def build(warn: true)
          ir = { version: IR::VERSION, name: name_of(@klass), config: @config.to_h.except(:engine), recursive: IR.recursive?(@klass), fields: fields }
          ir[:description] = @klass.model_description if @klass.model_description
          ir[:features] = IR.features(ir)
          ir = Frozen.copy(ir)
          ir[:fields].each { |field| Unbounded.warn(field[:type], "#{@label}##{field[:name]}", field[:location]) } if warn
          ir
        end

        private

        def name_of(klass) = MODULE_NAME.bind_call(klass)

        # The class's fields, each with the custom validators that run on it.
        def fields
          fields = IR.declared(@klass).map { |name, (owner, field)| field(name, owner, field) }
          check_keys!(fields)
          by_field = validators(fields.map { |field| field[:name] })
          fields.each do |field|
            IR.nodes(field[:type]).each { |node| node[:validators].each { |method| check_validator!(method, item_of: field[:name]) } }
            field[:validators] = by_field[field[:name]] if by_field.key?(field[:name])
          end
        end

        def field(name, owner, field)
          raise DefinitionError, "field name #{name.inspect} is not an identifier" unless Attach::NAME.match?(name)

          check_reader!(name, owner, field) unless owner.equal?(@klass)

          out = { name: name, type: Nodes.finish(field.node, @config.pattern_timeout), required: field.required? }
          out[field.factory? ? :default_factory : :default] = field.default if field.default?
          key = field.key
          out[:key] = key.freeze if key && key != name.name
          location = Field.location(owner, name)
          out[:location] = location if location
          out.merge!(field.documentation)
        end

        # @param names [Array<Symbol>] the class's fields
        # @return [Hash{Symbol => Array<Symbol>}] field => the `Validates` methods that run on it
        def validators(names)
          IR.validators(@klass).each_with_object({}) do |(method, validated), by_field|
            check_validator!(method)
            validated.each do |field|
              raise DefinitionError, "#{@label}: Validates(:#{field}) above #{method}: #{@label} has no field #{field}" unless names.include?(field)

              (by_field[field] ||= []) << method
            end
          end
        end

        # A validator method (`Validates`, or `validate:` of a field's items) must be a singleton
        # method of the class taking the value as its one argument.
        def check_validator!(method, item_of: nil)
          singleton = @klass.singleton_class
          unless singleton.method_defined?(method) || singleton.private_method_defined?(method)
            what = item_of ? "the item validator #{method} of #{item_of} (validate: :#{method})" : "the validator #{method}"
            raise DefinitionError, "#{@label}: #{what} is #{item_of ? 'not' : 'declared but no longer'} defined" \
                                   "#{" (write def self.#{method}(item) in #{@label})" if item_of}"
          end

          Validators.check_arity!(singleton.instance_method(method), "#{@label}.#{method}")
        end

        # Two fields read from one name would both get its value.
        def check_keys!(fields)
          fields.group_by { |field| IR.key(field) }.each do |key, same|
            next if same.size == 1

            raise DefinitionError, "#{@label}: fields #{same.map { |field| field[:name] }.join(', ')} are all written #{key.inspect}"
          end
        end

        # An inherited field's reader must still be the one its `Field` annotates: a subclass
        # redefines a field only with `Field(...)` + `attr_reader`, and cannot remove one.
        def check_reader!(name, owner, field)
          inherited = "#{@label}: the inherited field #{name} (declared in #{name_of(owner) || owner.inspect})"
          raise DefinitionError, "#{inherited} has no public reader; removing an inherited field is not supported" unless @klass.public_method_defined?(name)
          return if @klass.annotations_for(name, Field).first.equal?(field)

          by = @klass.instance_method(name).owner
          raise DefinitionError, "#{inherited} has a reader without a Field in #{name_of(by) || by.inspect}; " \
                                 "redeclare it with Field(...) above attr_reader :#{name}"
        end
      end
    end
  end
end

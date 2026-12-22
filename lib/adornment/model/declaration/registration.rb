# frozen_string_literal: true

module Adornment
  module Model
    # How fields get into a class, the same for every engine. adornment-core attaches annotations to
    # methods; the model only reads what core recorded, and never hooks or overrides a method definition:
    #
    # 1. `Field(...)` builds the annotation and records where it was written ({Field}).
    # 2. adornment-core holds it pending until the next method is defined, and attaches it to
    #    that method, asking {Field#validate} first; {Attach.check!} accepts only an `attr_reader`.
    # 3. A subclass inherits the fields ({IR.declared}); a `Field` for an inherited name replaces
    #    that field, and `Model[...]` in the subclass overrides the configuration.
    # 4. Compilation checks what needs the whole class ({Schema::Builder}: an inherited field's reader
    #    redefined without a `Field`) and fixes the fields ({Compilation}); a `Field` after it raises.

    # The annotation types a Model class declares with (`Field(...)` and `Validates(...)` exist
    # only after the include).
    DECLARING = Adornment[Field, Validates]

    # Checks of the method a `Field` attaches to, run by core when the method is defined. Core
    # prefixes messages with `Owner#name` and re-raises as `Adornment::DefinitionError`.
    # @api private
    module Attach
      # Field names become ivars, hash keys and constant name parts.
      NAME = /\A[a-z_][a-zA-Z0-9_]*\z/
      # Names Ruby always makes private, so their reader could not be read (`to_h` calls it).
      ALWAYS_PRIVATE = %i[initialize initialize_copy initialize_dup initialize_clone].freeze

      # @param site [Adornment::Core::Site]
      # @return [void]
      # @raise [DefinitionError]
      def self.check!(site)
        owner = site.owner
        if owner.respond_to?(:model_compiled?) && owner.model_compiled?
          raise DefinitionError, "#{owner.name || owner.inspect} is already compiled (it was used, or compile_all! ran); " \
                                 "declare every Field before the first use"
        end
        name = site.name
        raise DefinitionError, "Field annotates a reader, not a setter (DTOs are immutable)" if name.end_with?("=")
        raise DefinitionError, "field name #{name.inspect} must match #{NAME.inspect}" unless NAME.match?(name)
        if name.start_with?("__model") || Object.public_method_defined?(name) || InstanceMethods.public_method_defined?(name) ||
           ALWAYS_PRIVATE.include?(name)
          raise DefinitionError, "field name #{name.inspect} would replace a method every DTO needs"
        end

        method = site.method
        return if method.parameters.empty? && RubyVM::InstructionSequence.of(method).nil? && method.original_name == name

        raise DefinitionError, "Field must be followed by `attr_reader :#{name}`, not a def " \
                               "(the generated initializer sets @#{name} directly)"
      end
    end
  end
end

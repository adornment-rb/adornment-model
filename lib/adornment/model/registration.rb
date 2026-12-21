# frozen_string_literal: true

module Adornment
  module Model
    # How fields get into a class, the same for every engine:
    #
    # 1. `Field(...)` builds the annotation and records where it was written ({Field}).
    # 2. adornment-core holds it pending until the next method is defined, and attaches it to
    #    that method; {Attach.check!} accepts only an `attr_reader` (core's `method_added` flow,
    #    through `Field#validate`).
    # 3. A subclass inherits the fields ({IR.declared}); a `Field` for an inherited name replaces
    #    that field, and `Model[...]` in the subclass overrides the configuration.
    # 4. Compilation fixes the fields ({Compilation}); a `Field` after it raises.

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

    # The class-body side of registration, extended into every Model class: one reader per
    # `Field`, no writers, and a subclass gets its own stubs.
    module Registration
      # One reader per `Field`: `attr_reader :a, :b` would leave `b` without one. A Field's name
      # must be an identifier ({Attach::NAME}), checked before Ruby's own attribute-name check.
      def attr_reader(*names)
        model_check_macro!(:attr_reader, names, "declare one attr_reader per Field") unless names.size == 1
        unless Attach::NAME.match?(names.first.to_s)
          model_check_macro!(:attr_reader, names, "a field name must match #{Attach::NAME.inspect}")
        end
        model_check_inherited!(names) unless pending_adornments.any?(Field)
        super
      end

      def attr(*names)
        model_check_macro!(:attr, names, "declare one attr_reader per Field") unless names.size == 1
        super
      end

      def attr_writer(*names)
        model_check_macro!(:attr_writer, names, "DTOs are immutable: use attr_reader")
        super
      end

      def attr_accessor(*names)
        model_check_macro!(:attr_accessor, names, "DTOs are immutable: use attr_reader")
        super
      end

      public :attr_reader, :attr, :attr_writer, :attr_accessor # as Module's own

      private

      # A subclass inherits the fields and the configuration; it gets its own stubs, so its first
      # use compiles its own methods.
      def inherited(subclass)
        super
        Compilation.install_stubs(subclass)
        Compilation.register(subclass)
      end

      # A reader for an inherited field's name without a Field above it would leave the field
      # declared with a reader it does not annotate.
      def model_check_inherited!(names)
        field = names.first.to_sym
        return unless Model.model?(superclass) && IR.declared(superclass).key?(field)

        raise DefinitionError, "#{name || inspect}: attr_reader :#{field} redeclares the inherited field #{field} without a Field; " \
                               "write Field(...) above it (the redeclaration replaces the field entirely)"
      end

      # Raises (clearing the pending declarations) when a Field waits for this macro.
      def model_check_macro!(macro, names, problem)
        return unless pending_adornments.any?(Field)

        begin
          verify_adornments!
        rescue Adornment::LeftoverAnnotations
          nil
        end
        raise DefinitionError, "#{name || inspect}: Field above #{macro} #{names.map(&:inspect).join(', ')}: #{problem}"
      end
    end
  end
end

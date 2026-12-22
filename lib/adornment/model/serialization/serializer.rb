# frozen_string_literal: true

module Adornment
  module Model
    # Writes instances as Hashes. There is one serializer per output, and outputs differ in the
    # names they write:
    #
    #   to_h                     Serializer::TO_H                { full_name: "Ann" }
    #   to_wire                  Serializer::TO_WIRE[:declared]  { "full_name" => "Ann" }
    #   cased(:camel).to_wire    Serializer::TO_WIRE[:camel]     { "fullName" => "Ann" }
    #
    # The rules they share:
    #
    # - A nested instance, list item or map value is written by its *declared* class, so a
    #   subclass's own fields never appear. A value of another class is kept as it is.
    # - Lists are new Arrays and maps new Hashes.
    # - An instance inside an `Any` or an `AnyOf` is written by its own class; the rest of the value
    #   is data and stays as it is, Hash keys included ({#any}).
    # - A field left {Unset} is left out.
    #
    # {#install} generates one method per class and output ({#source}). It writes scalars, nested
    # instances and flat lists itself, and calls {#value} for the rest:
    #
    #   def self.__model_dump(dto)
    #     d0 = dto.name
    #     d1 = dto.address
    #     d1 = MODEL_DUMP[1].__model_dump(d1) if MODEL_DUMP[1] === d1
    #     d2 = dto.labels
    #     d2 = MODEL_DUMP[0].value(MODEL_DUMP[2], d2)
    #     dto.instance_of?(self) ? { name: d0, address: d1, labels: d2 } : MODEL_DUMP[0].given({ name: d0, ... })
    #   end
    #
    # The table (`MODEL_DUMP`) is a private constant of the class. It holds the serializer, then the
    # nested classes and type nodes the source refers to. The method is `def self.`, not in a
    # `class << self` body, where reading the table is slower under YJIT (~15% on a 1000-item list).
    # @api private
    class Serializer
      # The item kinds of a list {#value} walks (other items are kept: the list is only copied).
      WALKED = %i[list map any any_of].freeze
      # Read with Ruby's own methods: an `Any` value may be of a subclass.
      CLASS_OF = ::Kernel.instance_method(:class)
      TRANSFORM_VALUES = ::Hash.instance_method(:transform_values)
      private_constant :WALKED, :CLASS_OF, :TRANSFORM_VALUES

      attr_reader :method_name

      # @param method_name [Symbol] the generated method
      # @param table [Symbol] the constant its source refers to
      def initialize(method_name, table)
        @method_name = method_name
        @table = table
      end

      # Generates the method on a class.
      # @param klass [Class]
      # @param ir [Hash] the class's {IR}
      # @return [void]
      # @raise [DefinitionError] when the class defines the table's constant itself
      def install(klass, ir)
        label = Shared.label(klass)
        if klass.const_defined?(@table, false)
          raise DefinitionError, "#{label} defines #{@table}; Model classes reserve constants starting with MODEL_"
        end

        refs = [self]
        source = source(klass, ir, refs)
        klass.const_set(@table, refs.freeze)
        klass.send(:private_constant, @table)
        klass.class_eval(source, "(adornment-model) #{label} #{@method_name}", 1)
      end

      # @param refs [Array] the table: filled with what the source refers to, by index
      # @return [String] nothing is printed into it but field names, keys (both checked) and indexes
      def source(klass, ir, refs = [self])
        names = Shared.field_names(ir)
        lines = ir[:fields].each_with_index.map do |field, i|
          "  d#{i} = dto.#{names[i]}\n#{conversion(field[:type], "d#{i}", refs)}"
        end
        hash = "{ #{ir[:fields].each_with_index.map { |field, i| "#{name(klass, field)} d#{i}" }.join(', ')} }"
        given = "#{@table}[0].given(#{hash})"
        # A subclass may have declared a field again, with `default: Unset`.
        hash = unset?(ir) ? given : "dto.instance_of?(self) ? #{hash} : #{given}"
        "def self.#{@method_name}(dto)\n#{lines.join}  #{hash}\nend\n"
      end

      # One value as this output writes it.
      # @param node [Hash] its IR type node
      # @param value [Object] a stored value, or one written already (its instances are Hashes, which
      #   are kept)
      # @return [Object]
      def value(node, value)
        case node[:kind]
        when :dto then node[:class] === value ? node[:class].__send__(@method_name, value) : value
        when :list then ::Array === value ? value.map { |item| value(node[:item], item) } : value
        when :map then ::Hash === value ? map(node[:value], value) : value
        when :any, :any_of then any(value)
        else value
        end
      end

      # An `Any` value as this output writes it: the instances in it, at any depth inside Arrays and
      # Hash values, written by their own classes. A cycle is kept as stored where it closes.
      # @param value [Object] a stored value
      # @param around [Array(Object, Array), nil] the containers `value` is in, innermost first
      # @return [Object]
      def any(value, around = nil)
        return instance(value) if InstanceMethods === value

        ::Array === value || ::Hash === value ? container(value, around) : value
      end

      # @param hash [Hash] a new Hash of field values
      # @return [Hash] the same one, without the fields left {Unset}
      def given(hash) = hash.delete_if { |_, value| Unset.equal?(value) }

      private

      def container(value, around)
        return value if open?(value, around)

        around = [value, around]
        return ::Array.new(value).map { |item| any(item, around) } if ::Array === value

        TRANSFORM_VALUES.bind_call(value) { |item| any(item, around) }
      end

      def open?(value, around)
        around = around[1] until around.nil? || around[0].equal?(value)
        !around.nil?
      end

      # An instance written by its own class.
      def instance(dto) = CLASS_OF.bind_call(dto).__send__(@method_name, dto)

      def map(node, map) = map.transform_values { |item| value(node, item) }

      # The line writing the value in the local `var`, or nil for a value kept as it is.
      def conversion(type, var, refs)
        ref = ->(object) { "#{@table}[#{(refs << object).size - 1}]" }
        case type[:kind]
        when :dto
          klass = ref.(type[:class])
          "  #{var} = #{klass}.#{@method_name}(#{var}) if #{klass} === #{var}\n"
        when :list then list_conversion(type, var, ref)
        when :map then walk(type, var, ref)
        when :any, :any_of then "  #{var} = #{@table}[0].any(#{var})\n"
        end
      end

      def list_conversion(type, var, ref)
        item = type[:item]
        return walk(type, var, ref) if WALKED.include?(item[:kind])
        return "  #{var} = ::Array.new(#{var}) if ::Array === #{var}\n" unless item[:kind] == :dto

        klass = ref.(item[:class])
        "  #{var} = #{var}.map { |x| #{klass} === x ? #{klass}.#{@method_name}(x) : x } if ::Array === #{var}\n"
      end

      def walk(type, var, ref) = "  #{var} = #{@table}[0].value(#{ref.(type)}, #{var})\n"

      # `to_h`: the Ruby names, map keys as stored, and `Any` containers as stored unless an
      # instance is inside.
      class ToH < Serializer
        def initialize = super(:__model_dump, :MODEL_DUMP)

        private

        def name(_klass, field) = "#{field[:name].name}:"
        def unset?(ir) = ir[:fields].any? { |field| Unset.equal?(field[:default]) }

        # Only a container with an instance inside it is copied.
        def container(value, around)
          instance_inside?(value, {}.compare_by_identity) ? super : value
        end

        def instance_inside?(value, seen)
          return true if InstanceMethods === value
          return false unless ::Array === value || ::Hash === value
          return false if seen.key?(value)

          seen[value] = true
          (::Array === value ? ::Array.new(value) : ::Hash[value].values).any? { |item| instance_inside?(item, seen) }
        end
      end

      # `to_wire`: the names outside Ruby ({Casing.key}), in one casing. A renaming casing writes map
      # keys in it too. Every container is new.
      class ToWire < Serializer
        attr_reader :casing

        # @param casing [Symbol] one of {Casing::STYLES}
        def initialize(casing)
          @casing = casing
          declared = casing == :declared
          super(declared ? :__model_to_wire : :"__model_to_wire_#{casing}", declared ? :MODEL_WIRE : :"MODEL_WIRE_#{casing.upcase}")
        end

        private

        def name(klass, field)
          key = Casing.key(klass, field, @casing)
          raise DefinitionError, "#{Shared.label(klass)}: key #{key.inspect} cannot be written" unless Field::KEY.match?(key)

          "\"#{key}\" =>"
        end

        # An `Any` field, or a field of an unfrozen instance, may be given {Unset} itself.
        def unset?(ir) = !ir[:config][:frozen] || ir[:fields].any? { |field| Unset.equal?(field[:default]) || field[:type][:kind] == :any }

        # @raise [Casing::KeyConflict]
        def map(node, map)
          return super if @casing == :declared

          Casing.write_map(map, @casing) { |item| value(node, item) }
        end

        def instance(dto)
          Casing.install([CLASS_OF.bind_call(dto)], @casing) # unless it was
          super
        end
      end

      TO_H = ToH.new.freeze
      # Casing => its serializer.
      TO_WIRE = Casing::STYLES.to_h { |casing| [casing, ToWire.new(casing).freeze] }.freeze

      # Whether the names of `klass`, or of a class its fields lead to, may differ outside Ruby: when
      # they cannot, `to_h` and `to_wire` are the same JSON.
      # @param klass [Class]
      # @return [Boolean]
      def self.renames?(klass)
        found = klass.instance_variable_get(:@__model_renames)
        return found unless found.nil?

        klass.instance_variable_set(:@__model_renames, reaches_renamed?(klass, {}.compare_by_identity))
      end

      def self.reaches_renamed?(klass, seen)
        return false if seen.key?(klass)

        seen[klass] = true
        klass.schema[:fields].any? do |field|
          field.key?(:key) || IR.nodes(field[:type]).any? do |node|
            %i[any any_of].include?(node[:kind]) || (node[:class] && reaches_renamed?(node[:class], seen))
          end
        end
      end
      private_class_method :reaches_renamed?
    end
  end
end

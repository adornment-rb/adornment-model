# frozen_string_literal: true

module Adornment
  module Model
    module Shared
      # `__model_dump(instance)`, behind every engine's `to_h`: this class's declared fields of an
      # instance of this class or of a subclass, as a new Hash. A nested instance or instance item
      # is dumped by its declared class, never by the value's own class, so a subclass's own
      # fields never appear; a value of another class is kept as it is. A list is a new Array, a map
      # a new Hash (its values converted as list items are). Inside an `Any` value, instances are
      # dumped by their own class ({.any}).
      #
      # Generated source: field names (checked against {Attach::NAME}) and indexes into the
      # class's private constant `MODEL_DUMP`: the declared classes of its nested fields, and the
      # IR type nodes of its lists of lists.
      #
      # The methods are `def self.`, not in a `class << self` body: a string `class_eval` keeps the
      # caller's lexical scope, and generated code evaluated from inside a singleton class body
      # reads `MODEL_DUMP` slower under YJIT (`to_h` of a 1000-item list: ~15%).
      module Dumper
        # The constant holding the nested classes.
        CONSTANT = :MODEL_DUMP

        # Field kind => the line converting `d` (the field's value), given the nested class
        # reference `c`; a kind not here is kept as it is.
        CONVERSIONS = {
          dto: "  %<d>s = %<c>s.__model_dump(%<d>s) if %<c>s === %<d>s\n",
          dto_list: "  %<d>s = %<d>s.map { |x| %<c>s === x ? %<c>s.__model_dump(x) : x } if ::Array === %<d>s\n",
          list: "  %<d>s = ::Array.new(%<d>s) if ::Array === %<d>s\n",
          # A list of lists, or of Any: %<c>s is the list's IR type node, walked by {Dumper.list}.
          nested_list: "  %<d>s = ::Adornment::Model::Shared::Dumper.list(%<c>s, %<d>s) if ::Array === %<d>s\n",
          any: "  %<d>s = ::Adornment::Model::Shared::Dumper.any(%<d>s)\n",
          # A map: %<c>s is its IR type node, walked by {Dumper.map}.
          map: "  %<d>s = ::Adornment::Model::Shared::Dumper.map(%<c>s, %<d>s) if ::Hash === %<d>s\n"
        }.freeze

        CLASS_OF = ::Kernel.instance_method(:class)
        IDENTITY = ::Hash.instance_method(:compare_by_identity?)
        EACH_PAIR = ::Hash.instance_method(:each_pair)
        private_constant :CLASS_OF, :IDENTITY, :EACH_PAIR

        # A list of lists as `to_h` gives it: a new Array at every level, items of a nested class
        # dumped by their declared class (a value of another class is kept as it is).
        # @param node [Hash] the list's IR type node
        # @param list [Array]
        # @return [Array]
        def self.list(node, list)
          item = node[:item]
          list.map { |value| value(item, value) }
        end

        # A map as `to_h` gives it: a new Hash, its values converted as list items are.
        # @param node [Hash] the map's IR type node
        # @param map [Hash] a stored map (a plain Hash)
        # @return [Hash]
        def self.map(node, map)
          value = node[:value]
          map.to_h { |key, entry| [key, value(value, entry)] }
        end

        # One value as `to_h` gives it, by its IR type node: a field's, a list item's or a map
        # value's. Codegen's dump validators call it for what they do not dump themselves.
        # @api private
        # @param node [Hash] the value's IR type node
        # @param value [Object] a stored value (or, in a dump validator, one already dumped: dumped
        #   Hashes are no instances, so they are kept)
        # @return [Object]
        def self.value(node, value)
          case node[:kind]
          when :list then ::Array === value ? list(node, value) : value
          when :map then ::Hash === value ? map(node, value) : value
          when :dto then node[:class] === value ? node[:class].__model_dump(value) : value
          when :any, :any_of then any(value)
          else value
          end
        end
        # An `Any` value as `to_h` gives it (Pydantic's `model_dump`): a model instance dumped by its
        # own class, also inside Arrays and Hash values, at any depth, in new Arrays and Hashes; any
        # other value, and a container with no instance inside, as stored. Read with Ruby's own
        # methods (a value kept as given may be a subclass); a cycle is kept as stored where it closes.
        # @param value [Object] a stored `Any` value
        # @return [Object]
        def self.any(value)
          return CLASS_OF.bind_call(value).__model_dump(value) if InstanceMethods === value
          return value unless (::Array === value || ::Hash === value) && instance_inside?(value, {}.compare_by_identity)

          dump_any(value, {}.compare_by_identity)
        end

        # @param hash [Hash] a new Hash of field values
        # @return [Hash] the same one without the fields left {Unset}
        def self.given(hash) = hash.delete_if { |_, value| Unset.equal?(value) }

        def self.instance_inside?(value, seen)
          return true if InstanceMethods === value
          return false unless ::Array === value || ::Hash === value
          return false if seen.key?(value)

          seen[value] = true
          (::Array === value ? ::Array.new(value) : ::Hash[value].values).any? { |v| instance_inside?(v, seen) }
        end

        def self.dump_any(value, open)
          return CLASS_OF.bind_call(value).__model_dump(value) if InstanceMethods === value
          return value unless ::Array === value || ::Hash === value
          return value if open.key?(value)

          open[value] = true
          changed = false
          dump = ->(v) { (d = dump_any(v, open)).equal?(v) ? v : (changed = true) && d }
          out = ::Array === value ? ::Array.new(value).map!(&dump) : plain_hash(value).transform_values!(&dump)
          open.delete(value)
          # A container with no instance inside it stays the stored one.
          changed ? out : value
        end

        # A new Hash with the same pairs, its keys not hashed again (an identity Hash stays one).
        def self.plain_hash(value)
          return ::Hash[value] unless IDENTITY.bind_call(value)

          out = {}.compare_by_identity
          EACH_PAIR.bind_call(value) { |k, v| out[k] = v }
          out
        end
        private_class_method :instance_inside?, :dump_any, :plain_hash

        # @param klass [Class]
        # @param ir [Hash] the class's {IR}
        # @return [String] the source it evaluated on the class
        # @raise [DefinitionError] when the class defines the constant itself
        def self.install(klass, ir)
          classes = []
          source = source(ir, classes)
          if klass.const_defined?(CONSTANT, false)
            raise DefinitionError, "#{Shared.label(klass)} defines #{CONSTANT}; Model classes reserve constants starting with MODEL_"
          end

          klass.const_set(CONSTANT, classes.freeze)
          klass.send(:private_constant, CONSTANT)
          klass.class_eval(source, "(adornment-model) #{Shared.label(klass)} __model_dump", 1)
          source
        end

        # @param ir [Hash]
        # @param classes [Array] filled with the nested classes, in the order the source indexes them
        # @return [String]
        def self.source(ir, classes = [])
          names = Shared.field_names(ir)
          lines = ir[:fields].each_with_index.map do |field, i|
            kind, klass = conversion(field)
            line = "  d#{i} = dto.#{names[i]}\n"
            next line unless kind

            ref = ("#{CONSTANT}[#{(classes << klass).size - 1}]" if klass)
            line + format(CONVERSIONS.fetch(kind), d: "d#{i}", c: ref)
          end
          pairs = names.each_with_index.map { |name, i| "#{name}: d#{i}" }.join(", ")
          hash = "{ #{pairs} }"
          hash = "::Adornment::Model::Shared::Dumper.given(#{hash})" if ir[:fields].any? { |field| Unset.equal?(field[:default]) }
          "def self.__model_dump(dto)\n#{lines.join}  #{hash}\nend\n"
        end

        # `__model_to_wire_<casing>(dto)`, behind {Casing::Variant#to_wire}: as `__model_dump`, but
        # under the fields' keys in the casing, nested instances through their classes' own
        # `__model_to_wire_<casing>`, and maps, lists of lists and `Any` values through
        # {Casing.dump}. The keys printed into the source are checked against {Field::KEY}.
        # @param klass [Class]
        # @param ir [Hash] the class's {IR} (declared names: the readers)
        # @param casing [Symbol] one of {Casing::RENAMING}
        # @return [String] the source it evaluated on the class
        def self.install_casing(klass, ir, casing)
          constant = :"MODEL_WIRE_#{casing.upcase}"
          refs = []
          method = "__model_to_wire_#{casing}"
          names = Shared.field_names(ir)
          lines = ir[:fields].each_with_index.map do |field, i|
            kind, target = conversion(field)
            line = "  d#{i} = dto.#{names[i]}\n"
            ref = ->(object) { "#{constant}[#{(refs << object).size - 1}]" }
            case kind
            when :dto then line + "  d#{i} = #{ref.(target)}.#{method}(d#{i}) if #{ref.(target)} === d#{i}\n"
            when :dto_list
              c = ref.(target)
              line + "  d#{i} = d#{i}.map { |x| #{c} === x ? #{c}.#{method}(x) : x } if ::Array === d#{i}\n"
            when :list then line + format(CONVERSIONS.fetch(:list), d: "d#{i}", c: nil)
            when nil then line
            else line + "  d#{i} = ::Adornment::Model::Casing.dump(#{ref.(field[:type])}, d#{i}, :#{casing})\n"
            end
          end
          pairs = ir[:fields].each_with_index.map do |field, i|
            key = Casing.key(klass, field, casing)
            raise DefinitionError, "#{Shared.label(klass)}: key #{key.inspect} cannot be written" unless Field::KEY.match?(key)

            "\"#{key}\" => d#{i}"
          end
          hash = "{ #{pairs.join(', ')} }"
          hash = "::Adornment::Model::Shared::Dumper.given(#{hash})" if ir[:fields].any? { |field| Unset.equal?(field[:default]) }
          source = "def self.#{method}(dto)\n#{lines.join}  #{hash}\nend\n"
          raise DefinitionError, "#{Shared.label(klass)} defines #{constant}; Model classes reserve constants starting with MODEL_" if klass.const_defined?(constant, false)

          klass.const_set(constant, refs.freeze)
          klass.send(:private_constant, constant)
          klass.class_eval(source, "(adornment-model) #{Shared.label(klass)} #{method}", 1)
          source
        end

        # @return [Array(Symbol, Class)] the conversion kind and the class it dumps through
        def self.conversion(field)
          type = field[:type]
          return [:dto, type[:class]] if type[:kind] == :dto
          return [:any, nil] if %i[any any_of].include?(type[:kind])
          return [:map, type] if type[:kind] == :map
          return [nil, nil] unless type[:kind] == :list
          return [:nested_list, type] if %i[list any any_of map].include?(type[:item][:kind])

          type[:item][:kind] == :dto ? [:dto_list, type[:item][:class]] : [:list, nil]
        end
        private_class_method :conversion
      end
    end
  end
end

# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Rules
        # A nested model class: its own method reads the value, and its Failure is one node of ours.
        class ModelRule < Rule
          attr_reader :klass

          def initialize(node, path, context, coercer)
            super
            @node = node
            @klass = node[:class]
            @method = context.entry.name
            @deeper = context.deeper?(@klass)
            @output = context.entry.output
          end

          def apply(value, depth)
            return if @nullable && nil.equal?(value)
            return value if Rejected === value # by the {FastCheck}
            # An instance passes as it is.
            return @output == :instance ? value : @output.value(@node, value) if @klass === value

            value = @deeper ? @klass.__send__(@method, value, depth + 1) : @klass.__send__(@method, value)
            Failure === value ? refused(value) : value
          end

          # @param failure [Failure] what the class's method returned. (Not one given as the value: that is no
          #   Hash, and the class refuses it.)
          # @return [Rejected] the same under this place
          def refused(failure) = Rejected.new(Nested.new(@path, nil, failure))
        end

        # A method of a model class that reads a list of it. Every class has its own copy: in one shared loop,
        # the call of the class's method would see every class of the app, and Ruby could not cache it.
        module ModelList
          def self.name(entry) = :"__model_#{entry.name.to_s.delete_prefix('__model_')}_list"

          # @return [Symbol] the method's name
          def self.define(klass, entry)
            name = name(entry)
            Compilation::LOCK.synchronize do
              Compiler.evaluate(klass, source(name, klass, entry), [], name) unless klass.singleton_class.method_defined?(name, false)
            end
            name
          end

          def self.source(name, klass, entry)
            depth = ", depth" if IR.recursive?(klass)
            <<~RUBY
              def self.#{name}(list, path, depth = 0)
                out = ::Array.new(list.size)
                errors = nil
                i = 0
                while i < out.size
                  item = list[i]
                  if self === item
                    #{"item = #{entry.output.method_name}(item)" if entry.dump?}
                  elsif ::Adornment::Model::Failure === (item = #{entry.name}(item#{depth}))
                    (errors ||= []) << ::Adornment::Model::Nested.new(path, i, item)
                  end
                  out[i] = item
                  i += 1
                end
                errors ? ::Adornment::Model::Engines::Rules::RejectedItems.new(errors) : out#{'.freeze' unless entry.dump?}
              end
            RUBY
          end
          private_class_method :source
        end

        class ListRule < Rule
          # @return [Rule] of its items
          attr_reader :item

          def initialize(node, path, context, coercer)
            super
            @item = Rule.build(node[:item], EMPTY_PATH, context)
            @min, @max = node[:constraints].values_at(:min_items, :max_items)
            @freeze = !context.dump?
            @attributes = context.entry.attributes
            return unless ModelRule === @item && !@item.nullable?

            @models = ModelList.define(@item.klass, context.entry)
            @deeper = context.deeper?(@item.klass)
          end

          def apply(value, depth)
            return if @nullable && nil.equal?(value)
            return value if Rejected === value # by the {ModelList} of a {FastCheck}

            value = Attributes.list(value) if @attributes
            return @type_errors.for(value) unless ::Array === value

            size = List.size(value)
            return @errors[:max_items] if @max && size > @max
            return @errors[:min_items] if @min && size < @min

            # A subclass is copied before its own `[]` runs.
            array = ::Array
            list = value.instance_of?(array) ? value : array.new(value)
            return @item.klass.__send__(@models, list, @path, @deeper ? depth + 1 : 0) if @models

            # The items are read here, not in a method of their own: every level of a recursive class costs the
            # stack one frame less, and a Fiber's stack is small. ({MapRule} the same.)
            #
            # The result is the caller's Array when it is frozen and no item changed, else a frozen copy: made
            # first, for a custom validator may change the caller's while its items are read.
            own = @freeze && !list.frozen?
            list = list.dup if own
            errors = nil
            i = 0
            size = list.size
            while i < size
              given = list[i]
              item = @item.apply(given, depth)
              if Rejected === item then errors = item.add_under(@path, i, errors)
              elsif !item.equal?(given)
                list = list.dup unless own
                own = true
                list[i] = item
              end
              i += 1
            end
            return RejectedItems.new(errors) if errors

            @freeze ? list.freeze : list
          end
        end

        class MapRule < Rule
          # @return [Rule] of its keys, of its values
          attr_reader :key, :value

          def initialize(node, path, context, coercer)
            super
            key = node[:key]
            @key = Rule.build(key, Map::KEY_PATH, context, coercer: Coerce.for_key(key, context.config[:mode], context.entry.json))
            @value = Rule.build(node[:value], EMPTY_PATH, context)
            @min, @max = node[:constraints].values_at(:min_entries, :max_entries)
            @duplicate = context.rejected(Map::KEY_PATH, :duplicate_key)
            @snake = !context.entry.casing.nil?
            @freeze = !context.dump?
          end

          def apply(value, depth)
            return if @nullable && nil.equal?(value)
            return @type_errors.for(value) unless ::Hash === value

            size = Map.size(value)
            return @errors[:max_entries] if @max && size > @max
            return @errors[:min_entries] if @min && size < @min

            # The entries in input order, in a new Hash (the caller's when it is a frozen plain one and
            # nothing changed). An entry's errors are put under the key as given.
            map = value
            keys = Map.keys(map)
            values = Map.values(map)
            out = {}
            errors = nil
            changed = !(@freeze && Map.reusable?(map))
            i = 0
            size = keys.size
            while i < size
              given = keys[i]
              key = @key.apply(@snake ? Casing.read_key(given) : given, depth)
              key = @duplicate if !(Rejected === key) && out.key?(key)
              refused = Rejected === key
              errors = key.add_under(@path, Map.at(given), errors) if refused
              # The value's custom validators do not run under a refused key.
              value = (refused ? @value.unvalidated : @value).apply(values[i], depth)
              errors = value.add_under(@path, Map.at(given), errors) if Rejected === value
              changed ||= !(key.equal?(given) && value.equal?(values[i]))
              out[key] = value unless refused
              i += 1
            end
            return RejectedItems.new(errors) if errors
            return map unless changed

            @freeze ? out.freeze : out
          end
        end

        EMPTY_PATH = [].freeze

        class Rule
          BY_KIND = { integer: IntegerRule, float: FloatRule, string: StringRule, symbol: SymbolRule, boolean: BooleanRule,
                      time: TimeRule, date: DateRule, any_of: AnyOfRule, any: AnyRule,
                      dto: ModelRule, list: ListRule, map: MapRule }.freeze
        end
      end
    end
  end
end

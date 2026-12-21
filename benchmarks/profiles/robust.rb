# frozen_string_literal: true

# The robust hand-written baseline (IMPL=robust): each profile's plain validator rewritten to keep
# adornment-model's invariant, "never raises, never a wrong result, for any input value" (docs/codegen-proposal.md,
# "Robustness"). What it adds to the naive one (IMPL=plain):
#
# - the entry guard: the fast path only for an exact Hash with no default, no default proc and no
#   identity comparison; any other Hash is read through a plain copy;
# - text: ASCII-only or valid UTF-8, checked before any length, pattern or coercion;
# - Floats finite after any coercion;
# - type checks with `Module#===` (exact String: also `instance_of?`), never a method of the value;
# - nil tests that call no method of a truthy value (`(v ? false : v.nil?)`).
#
# The speed gate (check_ratio.rb) compares adornment-model (codegen) with this one.
module PlainRobust
  INT = /\A[+-]?[0-9]+\z/
  FLOAT = /\A[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?\z/
  UTF_8 = Encoding::UTF_8
  HASH_EACH_PAIR = Hash.instance_method(:each_pair)
  # A value that failed: the type (nil) or the text check (BAD_TEXT).
  BAD_TEXT = Object.new.freeze

  module_function

  # @return [Hash, nil] `input` itself when it is safe to read directly, a plain copy of any other
  #   Hash, nil for anything else
  def hash(input)
    return nil unless Hash === input
    return input if input.instance_of?(Hash) && ((d = input.default) ? false : d.nil?) &&
                    (input.default_proc ? false : true) && !input.compare_by_identity?

    copy = {}
    HASH_EACH_PAIR.bind_call(input) { |key, value| copy[key] = value }
    copy
  end

  def text?(s) = s.ascii_only? || (s.encoding.equal?(UTF_8) && s.valid_encoding?)

  # An exact String (or, lax, a plain copy of a String subclass or a Symbol's name) that is text;
  # BAD_TEXT when it is not text; nil otherwise.
  def string(value, lax)
    if String === value && value.instance_of?(String) then s = value
    elsif !lax then return nil
    elsif String === value then s = String.new(value)
    elsif Symbol === value then s = value.name
    else return nil
    end
    text?(s) ? s : BAD_TEXT
  end

  # Text of a lax coercion, as a plain String; nil when the value is not a String or not text.
  def lax_text(value)
    return nil unless String === value

    s = value.instance_of?(String) ? value : String.new(value)
    text?(s) ? s : nil
  end

  def integer(value, lax)
    return value if Integer === value
    return nil unless lax

    if Float === value then value.finite? && value == value.floor ? value.to_i : nil
    elsif (s = lax_text(value)) then INT.match?(s) ? s.to_i : nil
    end
  end

  # A finite Float (lax: from an Integer or float text), or nil.
  def float(value)
    number = if Float === value then value
             elsif Integer === value then value.to_f
             elsif (s = lax_text(value)) && FLOAT.match?(s) then Float(s, exception: false)
             end
    number&.finite? ? number : nil
  end

  def boolean(value, lax)
    return value if true.equal?(value) || false.equal?(value)
    return nil unless lax && (s = lax_text(value))

    if %w[true 1 on yes].any? { |t| t.casecmp(s).zero? } then true
    elsif %w[false 0 off no].any? { |t| t.casecmp(s).zero? } then false
    end
  end

  # One string field's error code, or nil when `s` passed the type and text checks.
  def string_issue(s) = (s ? (:encoding if BAD_TEXT.equal?(s)) : :type)

  # --- flat ----------------------------------------------------------------------------------------
  class Flat
    attr_reader :id, :name, :email, :age, :active

    KEYS = %w[id name email age active].freeze
    EMAIL = /@/

    def initialize(id, name, email, age, active)
      @id = id
      @name = name
      @email = email
      @age = age
      @active = active
      freeze
    end

    def self.validate(input, lax)
      input = PlainRobust.hash(input) or return({ [] => :type })

      errors = nil
      id = PlainRobust.integer(input["id"], lax)
      if id.nil? then (errors ||= {})[:id] = :type
      elsif id <= 0 then (errors ||= {})[:id] = :gt
      end
      name = PlainRobust.string(input["name"], lax)
      if (issue = PlainRobust.string_issue(name)) then (errors ||= {})[:name] = issue
      elsif name.length < 1 || name.length > 50 then (errors ||= {})[:name] = :length
      end
      email = PlainRobust.string(input["email"], lax)
      if (issue = PlainRobust.string_issue(email)) then (errors ||= {})[:email] = issue
      elsif !EMAIL.match?(email) then (errors ||= {})[:email] = :pattern
      end
      age = PlainRobust.integer(input["age"], lax)
      if age.nil? then (errors ||= {})[:age] = :type
      elsif age.negative? || age > 150 then (errors ||= {})[:age] = :range
      end
      active = PlainRobust.boolean(input["active"], lax)
      (errors ||= {})[:active] = :type if active.nil?
      input.each_key { |k| (errors ||= {})[k] = :extra unless KEYS.include?(k) } if input.size != 5
      return errors if errors

      name = name.dup.freeze unless name.frozen?
      email = email.dup.freeze unless email.frozen?
      new(id, name, email, age, active)
    end
  end

  # --- defaults ------------------------------------------------------------------------------------
  class Defaults
    attr_reader :id, :role, :nick, :limit, :active

    KEYS = %w[id role nick limit active].freeze

    def initialize(id, role, nick, limit, active)
      @id = id
      @role = role
      @nick = nick
      @limit = limit
      @active = active
      freeze
    end

    def self.validate(input)
      input = PlainRobust.hash(input) or return({ [] => :type })

      errors = nil
      seen = 0
      id = input["id"]
      seen += 1 unless (id ? false : id.nil?) && !input.key?("id")
      id = PlainRobust.integer(id, true)
      if id.nil? then (errors ||= {})[:id] = :type
      elsif id <= 0 then (errors ||= {})[:id] = :gt
      end
      role = input["role"]
      if (role ? false : role.nil?) && !input.key?("role") then role = "user"
      else
        seen += 1
        role = PlainRobust.string(role, true)
        if (issue = PlainRobust.string_issue(role)) then (errors ||= {})[:role] = issue
        elsif role.length > 10 then (errors ||= {})[:role] = :max_length
        end
      end
      nick = input["nick"]
      if (nick ? false : nick.nil?) then seen += 1 if input.key?("nick")
      else
        seen += 1
        nick = PlainRobust.string(nick, true)
        if (issue = PlainRobust.string_issue(nick)) then (errors ||= {})[:nick] = issue
        end
      end
      limit = input["limit"]
      if (limit ? false : limit.nil?) then input.key?("limit") ? seen += 1 : limit = 10
      else
        seen += 1
        limit = PlainRobust.integer(limit, true)
        if limit.nil? then (errors ||= {})[:limit] = :type
        elsif limit > 100 then (errors ||= {})[:limit] = :le
        end
      end
      active = input["active"]
      if (active ? false : active.nil?) && !input.key?("active") then active = true
      else
        seen += 1
        active = PlainRobust.boolean(active, true)
        (errors ||= {})[:active] = :type if active.nil?
      end
      input.each_key { |k| (errors ||= {})[k] = :extra unless KEYS.include?(k) } if seen != input.size
      return errors if errors

      role = role.dup.freeze unless role.frozen?
      nick = nick.dup.freeze unless nick.nil? || nick.frozen?
      new(id, role, nick, limit, active)
    end
  end

  # --- nested --------------------------------------------------------------------------------------
  module Nested
    def self.merge(errors, key, nested)
      errors ||= {}
      nested.each { |path, code| errors[[key, *path]] = code }
      errors
    end

    class Geo
      attr_reader :lat, :lng

      def initialize(lat, lng)
        @lat = lat
        @lng = lng
        freeze
      end

      def self.validate(input)
        input = PlainRobust.hash(input) or return({ [] => :type })

        errors = nil
        lat = PlainRobust.float(input["lat"])
        if lat.nil? then (errors ||= {})[[:lat]] = :type
        elsif lat < -90.0 || lat > 90.0 then (errors ||= {})[[:lat]] = :range
        end
        lng = PlainRobust.float(input["lng"])
        if lng.nil? then (errors ||= {})[[:lng]] = :type
        elsif lng < -180.0 || lng > 180.0 then (errors ||= {})[[:lng]] = :range
        end
        input.each_key { |k| (errors ||= {})[[k]] = :extra unless k == "lat" || k == "lng" } if input.size != 2
        errors || new(lat, lng)
      end
    end

    class Address
      attr_reader :street, :city, :geo

      KEYS = %w[street city geo].freeze

      def initialize(street, city, geo)
        @street = street
        @city = city
        @geo = geo
        freeze
      end

      def self.validate(input)
        input = PlainRobust.hash(input) or return({ [] => :type })

        errors = nil
        street = PlainRobust.string(input["street"], true)
        if (issue = PlainRobust.string_issue(street)) then (errors ||= {})[[:street]] = issue
        elsif street.empty? then (errors ||= {})[[:street]] = :min_length
        end
        city = PlainRobust.string(input["city"], true)
        if (issue = PlainRobust.string_issue(city)) then (errors ||= {})[[:city]] = issue
        end
        geo = input["geo"]
        unless Geo === geo
          geo = Geo.validate(geo)
          errors = Nested.merge(errors, :geo, geo) if geo.instance_of?(Hash)
        end
        input.each_key { |k| (errors ||= {})[[k]] = :extra unless KEYS.include?(k) } if input.size != 3
        return errors if errors

        street = street.dup.freeze unless street.frozen?
        city = city.dup.freeze unless city.frozen?
        new(street, city, geo)
      end
    end

    class Customer
      attr_reader :name, :address

      def initialize(name, address)
        @name = name
        @address = address
        freeze
      end

      def self.validate(input)
        input = PlainRobust.hash(input) or return({ [] => :type })

        errors = nil
        name = PlainRobust.string(input["name"], true)
        if (issue = PlainRobust.string_issue(name)) then (errors ||= {})[[:name]] = issue
        elsif name.empty? || name.length > 50 then (errors ||= {})[[:name]] = :length
        end
        address = input["address"]
        unless Address === address
          address = Address.validate(address)
          errors = Nested.merge(errors, :address, address) if address.instance_of?(Hash)
        end
        input.each_key { |k| (errors ||= {})[[k]] = :extra unless k == "name" || k == "address" } if input.size != 2
        return errors if errors

        name = name.dup.freeze unless name.frozen?
        new(name, address)
      end
    end
  end

  # --- array ---------------------------------------------------------------------------------------
  module List
    ITEM_KEYS = %w[sku qty price].freeze

    class Item
      attr_reader :sku, :qty, :price

      def initialize(sku, qty, price)
        @sku = sku
        @qty = qty
        @price = price
        freeze
      end

      def self.validate(input)
        input = PlainRobust.hash(input) or return({ [] => :type })

        errors = nil
        sku = PlainRobust.string(input["sku"], true)
        if (issue = PlainRobust.string_issue(sku)) then (errors ||= {})[[:sku]] = issue
        elsif !Profiles::Array1000::SKU.match?(sku) then (errors ||= {})[[:sku]] = :pattern
        end
        qty = PlainRobust.integer(input["qty"], true)
        if qty.nil? then (errors ||= {})[[:qty]] = :type
        elsif qty <= 0 then (errors ||= {})[[:qty]] = :gt
        end
        price = PlainRobust.float(input["price"])
        if price.nil? then (errors ||= {})[[:price]] = :type
        elsif price.negative? then (errors ||= {})[[:price]] = :ge
        end
        input.each_key { |k| (errors ||= {})[[k]] = :extra unless ITEM_KEYS.include?(k) } if input.size != 3
        return errors if errors

        sku = sku.dup.freeze unless sku.frozen?
        new(sku, qty, price)
      end
    end

    class Order
      attr_reader :items

      def initialize(items)
        @items = items
        freeze
      end
    end

    def self.validate(input)
      input = PlainRobust.hash(input) or return({ [] => :type })

      errors = nil
      list = input["items"]
      if !(Array === list) then (errors ||= {})[[:items]] = :type
      else
        list = Array.new(list) unless list.instance_of?(Array)
        if list.size > 5000 then (errors ||= {})[[:items]] = :max_items
        else
          out = Array.new(list.size)
          i = 0
          n = list.size
          while i < n
            item = list[i]
            unless Item === item
              item = Item.validate(item)
              if item.instance_of?(Hash)
                errors ||= {}
                item.each { |path, code| errors[[:items, i, *path]] = code }
              end
            end
            out[i] = item
            i += 1
          end
        end
      end
      input.each_key { |k| (errors ||= {})[[k]] = :extra unless k == "items" } if input.size != 1
      errors || Order.new(out.freeze)
    end
  end
end

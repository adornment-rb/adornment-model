# frozen_string_literal: true

require "json"

# The invariant: `validate` never raises and never returns a wrong result, for any input value.
# Every hostile value below goes into every position (the input itself, each field, the nested
# object, list items, keys), alone and then several at once (SEED=<n>, FUZZ=<n> cases). Each case
# must return a DTO or a Failure; a DTO may hold only values of the declared types (checked here
# without calling a method of the value); a Failure must render, every error's `to_h` (and so its
# `input`) included; `validate!` may raise only
# ValidationError.

module Adornment
  module Model
    module Conformance
      KERNEL_CLASS = Kernel.instance_method(:class)

      # Objects that claim to be what they are not, or raise from the methods a validator might call.
      module Hostile
        module_function

        def claimer
          Object.new.tap do |o|
            %i[is_a? kind_of? instance_of? respond_to? frozen? finite? ascii_only? valid_encoding? empty? nil? ==].each do |name|
              o.define_singleton_method(name) { |*| true }
            end
            o.define_singleton_method(:class) { String }
            o.define_singleton_method(:hash) { 0 }
            o.define_singleton_method(:eql?) { |*| true }
            o.define_singleton_method(:to_s) { "x" }
            o.define_singleton_method(:to_str) { "x" }
            o.define_singleton_method(:to_i) { 1 }
            o.define_singleton_method(:to_f) { 1.0 }
            o.define_singleton_method(:to_sym) { :x }
            o.define_singleton_method(:length) { 1 }
            o.define_singleton_method(:size) { 1 }
            o.define_singleton_method(:>) { |*| true }
            o.define_singleton_method(:<) { |*| true }
          end
        end

        def raiser
          Object.new.tap do |o|
            %i[is_a? kind_of? instance_of? respond_to? == eql? to_s to_str to_i to_f to_sym inspect class
               frozen? dup freeze length size hash nil? !].each do |name|
              o.define_singleton_method(name) { |*| raise "#{name} called" }
            end
          end
        end

        def lying_proc
          proc { |_, key| "default for #{key}" }.tap do |p|
            p.define_singleton_method(:!) { true }
            p.define_singleton_method(:nil?) { true }
          end
        end

        def basic = BasicObject.new

        def basic_missing
          Class.new(BasicObject) { def method_missing(name, *) = ::Kernel.raise("#{name} called") }.new
        end

        def lying_string
          Class.new(String) do
            def length = 0
            def ascii_only? = true
            def valid_encoding? = true
            def frozen? = true
            def hash = 0
            def eql?(*) = true
            def ==(*) = true
            def to_s = "lie"
          end.new("abc")
        end

        def lying_array
          Class.new(Array) do
            def [](*) = "lie"
            def size = 0
            def length = 0
            def each(*) = nil
            def frozen? = true
          end.new([1, 2])
        end

        def lying_hash
          Class.new(Hash) do
            def [](*) = "lie"
            def key?(*) = true
            def size = 0
            def default = nil
            def default_proc = nil
            def compare_by_identity? = false
            def each_key(*) = nil
          end.new.update("v" => 1)
        end

        def values
          [
            (+"\xFF").force_encoding(Encoding::UTF_8), (+"ab\xC3").force_encoding(Encoding::UTF_8),
            "abc".encode(Encoding::UTF_16LE), "7".encode(Encoding::UTF_32BE), "é".encode(Encoding::ISO_8859_1),
            (+"\xE9abc").force_encoding(Encoding::ASCII_8BIT), (+"\xE9").force_encoding(Encoding::US_ASCII),
            10**400, -10**400, 2**64, Float::INFINITY, -Float::INFINITY, Float::NAN, Rational(1, 3), Complex(1, 1),
            Hash.new(42), Hash.new { |_, k| raise "default proc called for #{k.inspect}" }, {}.compare_by_identity.update(String.new("v") => 1),
            Hash.new(claimer), Hash.new(raiser), # defaults whose own `nil?` lies or raises
            Hash.new(&lying_proc), # a default proc whose `!` and `nil?` claim it is not there
            lying_string, lying_array, lying_hash, claimer, raiser, basic, basic_missing,
            nil, true, false, :sym, "", "1", "true", [], {}, Object.new, Integer, Module.new, -> {}, Struct.new(:a).new(1)
          ]
        end
      end

      # An exception whose own methods raise.
      class HostileException < StandardError
        %i[message to_s inspect full_message backtrace class].each { |name| define_method(name) { |*| raise "#{name} called" } }
      end
    end
  end
end

# In Adornment::Model lexically, so class bodies written as blocks resolve List and Boolean.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: input-value fuzz" do
    let!(:inner) do
      dto("FuzzInner") do
        Field(Integer, gt: 0)
        attr_reader :v

        Field(Optional[String], pattern: /\A[a-z]+\z/, default: nil)
        attr_reader :w
      end
    end

    def outer(name, **config)
      dto(name, **config) do
        Field(Integer, gt: 0)
        attr_reader :i

        Field(Float, ge: 0.0)
        attr_reader :f

        Field(String, min_length: 1, pattern: /a/)
        attr_reader :s

        Field(Adornment::Model::Boolean)
        attr_reader :b

        Field(Symbol, in: %i[a b])
        attr_reader :y

        Field(FuzzInner)
        attr_reader :inner

        Field(List[Integer], max_items: 5)
        attr_reader :ints

        Field(List[String, max_length: 3])
        attr_reader :strs

        Field(List[FuzzInner], default: [])
        attr_reader :inners

        Field(Optional[String], default: "d")
        attr_reader :opt

        # Custom validators see only values that passed; a hostile exception must not escape.
        Validates(:opt, :s)
        def self.picky(value)
          raise Adornment::Model::Conformance::HostileException if value.empty? || value == "true"
          return Adornment::Model.error("one") if value == "1"

          "#{value}."
        end

        Validates(:inners, :ints)
        def self.count(value) = value.size > 3 ? raise(SystemStackError) : value
      end
    end


    # A subclass too (phase 5): a redeclared field, a new one, its own extra: setting.
    let(:classes) do
      lax = outer("FuzzLax", mode: :lax, extra: :forbid)
      child = Class.new(lax)
      stub_const("FuzzChild", child)
      child.include(Adornment::Model[extra: :ignore])
      child.class_eval do
        Field(String, max_length: 5, pattern: /b/)
        attr_reader :s

        Field(Optional[Integer], default: nil)
        attr_reader :more
      end
      [lax, outer("FuzzStrict", mode: :strict, extra: :ignore), child]
    end

    def valid_input
      { "i" => 1, "f" => 1.5, "s" => "abc", "b" => true, "y" => :a, "inner" => { "v" => 1, "w" => "ok" },
        "ints" => [1, 2], "strs" => %w[ab cd], "inners" => [{ "v" => 2 }], "opt" => "x" }
    end

    # Every place a value can go: [description, input builder].
    def positions(value)
      fields = valid_input.keys.map { |key| ["field #{key}", -> { valid_input.merge(key => value) }] }
      fields + [
        ["the input", -> { value }],
        ["nested field", -> { valid_input.merge("inner" => { "v" => value, "w" => value }) }],
        ["nested input", -> { valid_input.merge("inner" => value) }],
        ["list item", -> { valid_input.merge("ints" => [1, value], "strs" => ["a", value]) }],
        ["nested list item", -> { valid_input.merge("inners" => [{ "v" => 1 }, value, { "v" => value }]) }],
        ["undeclared key", -> { key_input(value) }]
      ]
    end

    # The value as a key: an identity Hash takes any key without calling its `hash`.
    def key_input(value)
      input = {}.compare_by_identity
      input.update(valid_input)
      input[value] = 1
      input
    end

    def exact?(value, type) = type === value && Adornment::Model::Conformance::KERNEL_CLASS.bind_call(value).equal?(type)
    def text?(string) = string.ascii_only? || (string.encoding == Encoding::UTF_8 && string.valid_encoding?)

    # Every field of a DTO holds a value of its declared type (exact classes, finite Floats, frozen
    # valid text, frozen plain Arrays), recursively.
    def check_dto(dto, klass)
      expect(exact?(dto, klass)).to be(true)
      expect(dto).to be_frozen
      klass.schema[:fields].each do |field|
        value = dto.instance_variable_get(:"@#{field[:name]}")
        next if value.nil? && (field[:optional] || field.key?(:default))

        check_value(value, field[:type])
      end
    end

    def check_value(value, type)
      case type[:kind]
      when :integer then expect(exact?(value, Integer)).to be(true)
      when :float then expect(exact?(value, Float) && value.finite?).to be(true)
      when :string then expect(exact?(value, String) && value.frozen? && text?(value)).to be(true)
      when :symbol then expect(exact?(value, Symbol)).to be(true)
      when :boolean then expect(true.equal?(value) || false.equal?(value)).to be(true)
      when :dto then check_dto(value, type[:class])
      when :list
        expect(exact?(value, Array) && value.frozen?).to be(true)
        value.each { |item| check_value(item, type[:item]) }
      end
    end

    def tally = @tally ||= Hash.new(0)

    def check_case(klass, input, label, via: :validate)
      result = begin
        klass.public_send(via, input)
      rescue Exception => e # rubocop:disable Lint/RescueException
        raise "#{label}: #{via} raised #{e.class}: #{e.message}"
      end
      tally[exact?(result, Adornment::Model::Failure) ? :failure : :dto] += 1
      if exact?(result, Adornment::Model::Failure)
        begin
          result.errors.each { |error| expect(exact?(error, Adornment::Model::Error)).to be(true) }
          # Each error's input is read by walking the hostile input: none of its methods may run.
          result.errors.each(&:to_h)
          result.messages
          result.inspect
        rescue Exception => e # rubocop:disable Lint/RescueException
          raise "#{label}: rendering the failure raised #{e.class}: #{e.message}"
        end
      else
        check_dto(result, klass)
        begin
          expect(result.to_h.keys).to eq(klass.schema[:fields].map { |f| f[:name] })
        rescue Exception => e # rubocop:disable Lint/RescueException
          raise "#{label}: to_h raised #{e.class}: #{e.message}"
        end
      end
      begin
        klass.public_send(:"#{via}!", input)
      rescue Adornment::Model::ValidationError
        nil
      rescue Exception => e # rubocop:disable Lint/RescueException
        raise "#{label}: #{via}! raised #{e.class}: #{e.message}"
      end
    end

    it "keeps the invariant for every hostile value in every position" do
      cases = 0
      classes.each do |klass|
        check_case(klass, valid_input, "#{klass.name} valid")
        Adornment::Model::Conformance::Hostile.values.each_with_index do |value, index|
          positions(value).each do |where, build|
            check_case(klass, build.call, "#{klass.name}: value ##{index} at #{where}")
            cases += 1
          end
        end
      end
      expect(cases).to eq(classes.size * Adornment::Model::Conformance::Hostile.values.size * positions(nil).size)
      # Not vacuous: hostile values that are harmless where they land give DTOs, which are checked.
      expect(tally[:dto]).to be > 50
      expect(tally[:failure]).to be > 500
      warn "fuzz: #{cases} positional cases, #{tally[:dto]} DTOs checked, #{tally[:failure]} failures rendered" if ENV["FUZZ_STATS"]
    end

    seed = Integer(ENV.fetch("SEED", Random.new_seed % 1_000_000))
    it "keeps the invariant with several hostile values at once (SEED=#{seed})" do
      random = Random.new(seed)
      values = Adornment::Model::Conformance::Hostile.values
      Integer(ENV.fetch("FUZZ", "400")).times do |n|
        input = valid_input
        random.rand(1..4).times do
          key = valid_input.keys.sample(random: random)
          value = values.sample(random: random)
          # now and then inside a list, next to another hostile value
          input = input.merge(key => random.rand < 0.3 ? [values.sample(random: random), value] : value)
        end
        classes.each { |klass| check_case(klass, input, "SEED=#{seed} case #{n}") }
      end
    end

    # validate_json: any argument, any bytes. Sources: every hostile value itself, the JSON forms of
    # inputs with hostile values where JSON can carry them, odd text and numbers spliced into valid
    # JSON, and valid JSON with random bytes flipped, cut or repeated.
    it "keeps the invariant for validate_json on any source (SEED=#{seed})" do
      random = Random.new(seed)
      valid = JSON.generate(valid_input)
      spliced = ['"\\ud800"', '"\\udc00"', '"\\u0000"', "1e400", "-1e400", "1#{'0' * 400}", "-0", "0.1e-400", "[[[[[]]]]]", "{}", "null",
                 "\"\xFF\"".b, "\"\xED\xA0\x80\"".b, ("[" * 120) + ("]" * 120)]
      sources = Adornment::Model::Conformance::Hostile.values.reject { |v| String === v } + Adornment::Model::Conformance::Hostile.values.grep(String)
      sources << valid << valid.encode(Encoding::UTF_16LE) << valid.b << (+valid).force_encoding(Encoding::US_ASCII)
      valid_input.each_key do |key|
        spliced.each { |text| sources << valid.b.sub(/"#{key}":/, %("#{key}":#{text.b},"#{key}_":)) }
      end
      Integer(ENV.fetch("FUZZ", "400")).times do
        bytes = valid.b
        case random.rand(3)
        when 0 then random.rand(1..4).times { bytes.setbyte(random.rand(bytes.bytesize), random.rand(256)) }
        when 1 then bytes = bytes.byteslice(0, random.rand(bytes.bytesize))
        else bytes = bytes.byteslice(0, i = random.rand(bytes.bytesize)) + bytes.byteslice(random.rand(i + 1)..)
        end
        sources << (random.rand < 0.5 ? bytes.force_encoding(Encoding::UTF_8) : bytes)
      end
      classes.each do |klass|
        check_case(klass, valid, "#{klass.name} valid JSON", via: :validate_json)
        parsed = JSON.parse(valid)
        parsed["y"] = parsed["y"].to_sym if klass.model_config.mode == :strict # read from text on the JSON path only
        expect(klass.validate_json(valid)).to eq(klass.validate(parsed))
        sources.each_with_index { |source, i| check_case(klass, source, "#{klass.name}: source ##{i}", via: :validate_json) }
      end
      expect(tally[:dto]).to be >= 4 # not vacuous: the lax class and the subclass take the valid source
    end
  end
end

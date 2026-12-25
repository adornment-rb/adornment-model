# frozen_string_literal: true

# Profile "lists": one field each, lax, string keys, undeclared keys forbidden, valid input as given. For
# check_rules.rb alone (SHAPES=1), so there is no other implementation: these are the shapes where the two engines
# read an item in different ways. Both read a scalar in place, one that may be nil too. SLOWER are those where the
# rules engine does more: it calls a rule for each item that is a list or a map, or a class that may be nil, and
# goes through a list of Strings a second time to copy them.
module Profiles
  module Lists
    CASES = {
      "list of 100 Integers" => ->(m) { [m::List[Integer], (1..100).to_a] },
      "list of 100 Integers, half of them nil" => ->(m) { [m::List[m::Optional[Integer]], [1, nil] * 50] },
      "list of 100 Strings, half of them nil" => ->(m) { [m::List[m::Optional[String]], ["text", nil] * 50] },
      "list of 100 objects or nil" => ->(m) { [m::List[m::Optional[item]], Array.new(100) { |i| { "id" => i } }] },
      "10 lists of 10 Integers" => ->(m) { [m::List[m::List[Integer]], Array.new(10) { (1..10).to_a }] },
      "map of 10 lists of 10 Integers" => ->(m) { [m::Map[String, m::List[Integer]], (1..10).to_h { |i| ["key#{i}", (1..10).to_a] }] }
    }.freeze
    SLOWER = ["list of 100 Strings, half of them nil", "list of 100 objects or nil", "10 lists of 10 Integers", "map of 10 lists of 10 Integers"].freeze

    module_function

    def cases(_impl)
      CASES.transform_values do |build|
        type, value = build.call(Adornment::Model)
        klass = klass(type)
        [->(input) { klass.validate(input) }, JSON.parse(JSON.generate("v" => value)), :ok]
      end
    end

    def klass(type)
      Class.new do
        include Adornment::Model[mode: :lax, extra: :forbid]
        Field(type)
        attr_reader :v
      end.__model_compile!
    end

    def item
      Class.new do
        include Adornment::Model[mode: :lax, extra: :forbid]
        Field(Integer)
        attr_reader :id
      end
    end
  end
end

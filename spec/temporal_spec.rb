# frozen_string_literal: true

RSpec.describe "Time and Date fields" do
  let(:event) do
    dto("SEvent") do
      Field(Time)
      attr_reader :at

      Field(Date, format: "%d/%m/%Y", default: Date.new(2026, 1, 1))
      attr_reader :day

      Field(Optional[Time], format: %i[iso8601 unix], default: nil)
      attr_reader :ts
    end
  end

  describe Model::JSONOutput do
    it "writes what JSON.generate writes, with Times and Dates as ISO 8601" do
      custom = Struct.new(:a) { def to_json(*) = %({"custom":#{a}}) }
      value = { "s" => "x", n: 1, f: 1.5, b: [true, nil], 1 => :sym, r: 3/2r, c: custom.new(2), o: Object.new.tap { |o| def o.to_s = "obj" } }
      expect(described_class.generate(value)).to eq(JSON.generate(value))
      expect(described_class.generate(at: Time.utc(2026, 10, 25, 13, 45, 30), local: Time.new(2026, 1, 2, 3, 4, 5.25r, "+09:00"),
                                      day: Date.new(2026, 10, 25)))
        .to eq('{"at":"2026-10-25T13:45:30Z","local":"2026-01-02T03:04:05.250000+09:00","day":"2026-10-25"}')
    end

    it "refuses what JSON refuses" do
      expect { described_class.generate(x: Float::NAN) }.to raise_error(JSON::GeneratorError)
    end

    # json before 2.15.2 keeps the nesting depth of a failed call in the Coder.
    it "still writes after values it refused" do
      cycle = {}
      cycle["self"] = cycle
      expect { described_class.generate(cycle) }.to raise_error(JSON::NestingError)
      expect(described_class.generate(a: 1)).to eq('{"a":1}')
      101.times { expect { described_class.generate(x: Float::NAN) }.to raise_error(JSON::GeneratorError) }
      expect(described_class.generate(a: 1)).to eq('{"a":1}')
    end
  end

  describe "JSON Schema" do
    it "is format date-time / date for ISO 8601, and names other formats with examples" do
      properties = event.json_schema["properties"]
      expect(properties["at"]).to eq("type" => "string", "format" => "date-time", "title" => "At")
      expect(properties["day"]).to eq("type" => "string", "description" => "A date in the format %d/%m/%Y", "examples" => ["25/10/2026"],
                                      "title" => "Day", "default" => "01/01/2026")
      expect(properties["ts"]).to eq("type" => [%w[string number], "null"].flatten, "description" => "A time in the format ISO 8601 or Unix time",
                                     "examples" => ["2026-10-25T13:45:30Z", 1_792_935_930], "title" => "Ts", "default" => nil)
    end

    it "is ISO 8601 for output, whatever the field reads" do
      properties = event.json_schema(mode: :output)["properties"]
      expect(properties.transform_values { |schema| schema.except("title") })
        .to eq("at" => { "type" => "string", "format" => "date-time" }, "day" => { "type" => "string", "format" => "date" },
               "ts" => { "type" => %w[string null], "format" => "date-time" })
    end
  end

  describe Model::TypeAdapter do
    it "validates one Time or Date like a field" do
      days = Model::TypeAdapter[Model::List[Date, format: "%d/%m/%Y"], max_items: 2]
      expect(days.validate(["25/10/2026"])).to eq([Date.new(2026, 10, 25)])
      expect(days.validate(["2026-10-25"]).errors.map { |e| [e.path, e.code] }).to eq([[[0], :date_parsing]])
      expect(days.json_schema["items"]).to include("type" => "string", "examples" => ["25/10/2026"])
    end
  end

  describe "the exact check" do
    it "does not trust Time.=== (ActiveSupport makes it match TimeWithZone)" do
      fake = Class.new { def to_s = "a time zone wrapper" }.new
      allow(Time).to receive(:===).and_wrap_original { |original, value| value.equal?(fake) || original.call(value) }
      expect(Time === fake).to be(true)
      %i[codegen plain].each do |engine|
        klass = dto("SExact#{engine}", engine: engine) { Field(Time); attr_reader :at }
        expect(klass.validate("at" => fake).errors.map(&:code)).to eq([:datetime_type])
      end
    end
  end

  describe "the IR" do
    it "has kind :time and :date with their formats, and the temporal feature" do
      fields = event.schema[:fields]
      expect(fields.map { |f| [f[:type][:kind], f[:type][:format]] }).to eq([[:time, %i[iso8601]], [:date, ["%d/%m/%Y"]], [:time, %i[iso8601 unix]]])
      expect(event.schema[:features]).to include(:temporal)
      expect(fields[1][:default]).to be_frozen
    end
  end

  describe "allocations" do
    it "allocates only the instance for frozen Times and Dates, and one copy for a Time that is not frozen" do
      klass = dto("SAlloc") { Field(Time); attr_reader :at; Field(Date); attr_reader :day }
      frozen = { "at" => Time.utc(2026).freeze, "day" => Date.new(2026).freeze }.freeze
      expect(allocations { klass.validate(frozen) }).to eq(1)
      thawed = { "at" => Time.utc(2026), "day" => Date.new(2026).freeze }.freeze
      expect(allocations { klass.validate(thawed) }).to eq(2)
    end
  end

  describe "ISO 8601 text read directly (PLAIN_DATE, PLAIN_TIME)" do
    temporal = Model::Temporal
    # What Ruby's own parser makes of the text, and whether the direct read gives exactly that. (Whitespace around
    # the text is the one difference: a field refuses it, conformance/temporal.rb.)
    slow = ->(kind, text) { temporal.build(kind, Date._iso8601(text)) || Model::INVALID }
    parts = lambda do |value|
      next [value.class, value, value.frozen?] unless value.is_a?(Time)

      [Time, value.to_r, value.utc?, value.utc_offset, value.zone, value.inspect, value.frozen?]
    end
    same = lambda do |kind, text|
      parts.(temporal::Parser.new(kind, temporal::DEFAULT).coerce(text)) == parts.(slow.(kind, text))
    end

    it "gives what Ruby's parser gives for every day, real or not" do
      days = [0, 1, 1900, 2000, 2023, 2024, 9999].product([*0..13], [*0..32]).map { |day| format("%04d-%02d-%02d", *day) }
      expect(days.reject { |day| same.(:date, day) && same.(:time, "#{day}T13:45:30Z") }).to eq([])
      real = days.select { |day| temporal::PLAIN_DATE.match?(day) }
      expect(real.size).to eq((6 * 365)) # years 1 to 9999, without February 29
      expect(days.count { |day| slow.(:date, day).is_a?(Date) }).to eq(real.size + 2) # 2000 and 2024 have one
    end

    it "gives what Ruby's parser gives for clock times, fractions and offsets" do
      clocks = %w[00:00:00 23:59:59 24:00:00 13:60:00 13:45:60 9:00:00 13:45]
      fractions = ["", ".5", ".123", ".123456789", ".1234567891", ".", ",5"]
      offsets = ["", "Z", "z", "+00:00", "-00:00", "+02:00", "-03:30", "+23:59", "+24:00", "+0200", "+02", " Z"]
      texts = clocks.product(fractions, offsets).map { |clock, fraction, offset| "2026-10-25T#{clock}#{fraction}#{offset}" }
      expect(texts.reject { |text| same.(:time, text) && same.(:date, text) }).to eq([])
      expect(texts.count { |text| temporal::PLAIN_TIME.match?(text) }).to eq(2 * 4 * 7)
    end
  end
end

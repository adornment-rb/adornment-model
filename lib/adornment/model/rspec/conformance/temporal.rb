# frozen_string_literal: true

require "json"
require "date"

# In Adornment::Model lexically, so class bodies written as blocks resolve List, Optional and Map.
module Adornment::Model
  RSpec.shared_examples "adornment-model conformance: times and dates (Time, Date)" do
    # Time and Date: exact values pass and are stored frozen; text becomes a value through the
    # field's formats (ISO 8601 by default); nothing is guessed or rolled over.
    let!(:event) do
      dto("TEvent") do
        Field(Time)
        attr_reader :at

        Field(Date)
        attr_reader :day
      end
    end

    def parsed(klass, input) = klass.validate(input).tap { |result| raise result.inspect if result.failure? }

    it "keeps an exact Time and Date, stored frozen, and leaves the caller's objects alone" do
      at = Time.new(2026, 10, 25, 10, 0, 0, "+09:00")
      day = Date.new(2026, 10, 25)
      result = parsed(event, "at" => at, "day" => day)
      expect([result.at, result.day]).to eq([at, day])
      expect([result.at.frozen?, result.day.frozen?, at.frozen?, day.frozen?]).to eq([true, true, false, false])
      frozen = Time.utc(2026).freeze
      expect(parsed(event, "at" => frozen, "day" => day).at).to equal(frozen)
    end

    it "refuses subclasses and DateTime: only exactly a Time or a Date" do
      sub_time = Class.new(Time).at(0)
      expect(codes(event.validate("at" => sub_time, "day" => DateTime.new(2026, 10, 25)))).to eq([:at] => :datetime_type, [:day] => :date_type)
    end

    it "reads ISO 8601 text: offsets kept, Z and no offset as UTC, fractions of a second" do
      expect(parsed(event, "at" => "2026-10-25T10:00:00+09:00", "day" => "2026-10-25").at.utc_offset).to eq(9 * 3600)
      utc = parsed(event, "at" => "2026-10-25T10:00:00Z", "day" => "2026-10-25").at
      naive = parsed(event, "at" => "2026-10-25T10:00:00", "day" => "2026-10-25").at
      expect([utc, utc.utc?, naive, naive.utc?]).to eq([Time.utc(2026, 10, 25, 10), true, Time.utc(2026, 10, 25, 10), true])
      expect(parsed(event, "at" => "2026-10-25T10:00:00.25Z", "day" => "2026-10-25").at.subsec).to eq(1/4r)
      expect(parsed(event, "at" => "2026-10-25T10:00Z", "day" => "2026-10-25").at).to eq(Time.utc(2026, 10, 25, 10))
    end

    it "refuses text that is not a real day and clock time, never rolling it over" do
      %w[2026-02-30T10:00:00Z 2026-10-25T24:00:00Z 2026-10-25T23:59:60Z 2026-10-25T10:00:00+25:00 2026-10-25T10:00:00Zjunk
         2026-10-25 26-10-25T10:00:00Z].each do |text|
        expect(codes(event.validate("at" => text, "day" => "2026-10-25"))).to eq({ [:at] => :datetime_parsing }), text
      end
      %w[2026-02-29 2026-13-01 2026-1-5 2026-10-25T10:00:00Z 2026-10-25x].each do |text|
        expect(codes(event.validate("at" => Time.utc(2026), "day" => text))).to eq({ [:day] => :date_parsing }), text
      end
      expect(parsed(event, "at" => Time.utc(2026), "day" => "2024-02-29").day).to eq(Date.new(2024, 2, 29))
      expect(parsed(event, "at" => Time.utc(2026), "day" => "2026-10-25T00:00:00Z").day).to eq(Date.new(2026, 10, 25))
    end

    it "reports parsing errors with the formats, and other values as type errors" do
      failure = event.validate("at" => "soon", "day" => 20_261_025)
      expect(failure.errors.map(&:to_h)).to eq(
        [{ type: :datetime_parsing, loc: [:at], msg: "Input should be a valid datetime in the format ISO 8601", input: "soon", ctx: { format: "ISO 8601" } },
         { type: :date_type, loc: [:day], msg: "Input should be a valid date", input: 20_261_025 }]
      )
      expect(codes(event.validate("at" => nil, "day" => "x" * 200))).to eq([:at] => :datetime_type, [:day] => :date_parsing)
      broken = (+"2026-10-25\xFF").force_encoding(Encoding::UTF_8)
      expect(codes(event.validate("at" => Time.utc(2026), "day" => broken))).to eq([:day] => :date_parsing)
    end

    it "takes text only from JSON in strict mode" do
      strict = dto("TStrict", mode: :strict) { Field(Time); attr_reader :at }
      expect(codes(strict.validate("at" => "2026-10-25T10:00:00Z"))).to eq([:at] => :datetime_type)
      expect(strict.validate("at" => Time.utc(2026)).at).to eq(Time.utc(2026))
      expect(strict.validate_json('{"at":"2026-10-25T10:00:00Z"}').at).to eq(Time.utc(2026, 10, 25, 10))
      expect(codes(strict.validate_json('{"at":1761386400}'))).to eq([:at] => :datetime_type)
    end

    it "reads the declared formats in order, and only those" do
      dated = dto("TFormats") do
        Field(Date, format: ["%d/%m/%Y", :iso8601])
        attr_reader :day

        Field(Optional[Time], format: :httpdate, default: nil)
        attr_reader :since

        Field(Optional[Time], format: :unix, default: nil)
        attr_reader :ts

        Field(Optional[Time], format: "%d.%m.%Y %H:%M", default: nil)
        attr_reader :pickup
      end
      expect(parsed(dated, "day" => "25/10/2026").day).to eq(Date.new(2026, 10, 25))
      expect(parsed(dated, "day" => "2026-10-25").day).to eq(Date.new(2026, 10, 25))
      expect(parsed(dated, "day" => "1/1/2026", "since" => "Sun, 25 Oct 2026 10:00:00 GMT").since).to eq(Time.utc(2026, 10, 25, 10))
      expect(parsed(dated, "day" => "1/1/2026", "ts" => 1_761_386_400).ts).to eq(Time.utc(2025, 10, 25, 10))
      expect(parsed(dated, "day" => "1/1/2026", "ts" => "1761386400.5").ts).to eq(Time.utc(2025, 10, 25, 10, 0, 0.5r))
      expect(parsed(dated, "day" => "1/1/2026", "pickup" => "25.10.2026 13:45").pickup).to eq(Time.utc(2026, 10, 25, 13, 45))
      failure = dated.validate("day" => "25/10/2026 junk", "since" => "2026-10-25T10:00:00Z", "ts" => "soon", "pickup" => "30.02.2026 10:00")
      expect(failure.errors.map { |e| [e.path, e.code, e.ctx] }).to eq(
        [[[:day], :date_parsing, { format: "%d/%m/%Y or ISO 8601" }], [[:since], :datetime_parsing, { format: "HTTP date" }],
         [[:ts], :datetime_parsing, { format: "Unix time" }], [[:pickup], :datetime_parsing, { format: "%d.%m.%Y %H:%M" }]]
      )
    end

    it "checks bounds of the field's own kind, shown as ISO 8601" do
      bounded = dto("TBounds") do
        Field(Time, ge: Time.utc(2020))
        attr_reader :at

        Field(Date, lt: Date.new(2027, 1, 1))
        attr_reader :day
      end
      failure = bounded.validate("at" => "2019-12-31T23:59:59Z", "day" => "2027-01-01")
      expect(failure.errors.map { |e| [e.code, e.message, e.ctx] }).to eq(
        [[:greater_than_equal, "Input should be greater than or equal to 2020-01-01T00:00:00Z", { ge: Time.utc(2020) }],
         [:less_than, "Input should be less than 2027-01-01", { lt: Date.new(2027, 1, 1) }]]
      )
      expect(parsed(bounded, "at" => "2020-01-01T09:00:00+09:00", "day" => "2026-12-31").at).to eq(Time.utc(2020))
    end

    it "stores defaults and factory results frozen" do
      defaults = dto("TDefaults") do
        Field(Time, default: Time.utc(2026))
        attr_reader :at

        Field(Date, default: -> { Date.new(2026, 1, 2) })
        attr_reader :day
      end
      result = parsed(defaults, {})
      expect([result.at, result.day, result.at.frozen?, result.day.frozen?]).to eq([Time.utc(2026), Date.new(2026, 1, 2), true, true])
    end

    it "goes wherever a type goes: Optional, List and Map values" do
      holder = dto("THolder") do
        Field(Optional[Time])
        attr_reader :at

        Field(List[Date, ge: Date.new(2020)], max_items: 3)
        attr_reader :days

        Field(Map[String, Time])
        attr_reader :by_name
      end
      result = parsed(holder, "at" => nil, "days" => ["2026-01-01", Date.new(2026, 1, 2)], "by_name" => { "a" => "2026-10-25T10:00:00Z" })
      expect([result.at, result.days, result.by_name]).to eq([nil, [Date.new(2026, 1, 1), Date.new(2026, 1, 2)], { "a" => Time.utc(2026, 10, 25, 10) }])
      expect(result.days.all?(&:frozen?)).to be(true)
      failure = holder.validate("at" => 5, "days" => ["2019-01-01", "x"], "by_name" => { "a" => "x" })
      expect(error_list(failure)).to eq([[[:at], :datetime_type], [[:days, 0], :greater_than_equal], [[:days, 1], :date_parsing], [[:by_name, "a"], :datetime_parsing]])
    end

    it "dumps Ruby values with to_h, and ISO 8601 with to_json" do
      result = parsed(event, "at" => "2026-10-25T10:00:00.5+09:00", "day" => "2026-10-25")
      expect(result.to_h).to eq(at: Time.new(2026, 10, 25, 10, 0, 0.5r, "+09:00"), day: Date.new(2026, 10, 25))
      expect(result.to_json).to eq('{"at":"2026-10-25T10:00:00.500000+09:00","day":"2026-10-25"}')
      expect(parsed(event, "at" => "2026-10-25T10:00:00Z", "day" => "2026-10-25").to_json).to include('"at":"2026-10-25T10:00:00Z"')
    end

    it "reads the same values from validate_json" do
      expect(event.validate_json('{"at":"2026-10-25T10:00:00Z","day":"2026-10-25"}').to_h).to eq(at: Time.utc(2026, 10, 25, 10), day: Date.new(2026, 10, 25))
      expect(codes(event.validate_json('{"at":"2026-02-30T00:00:00Z","day":null}'))).to eq([:at] => :datetime_parsing, [:day] => :date_type)
    end

    it "refuses mistakes where the field is declared" do
      expect { dto("TBad1") { Field(String, format: "%Y"); attr_reader :s } }.to raise_error(DefinitionError, /format: is not a constraint of String/)
      expect { dto("TBad2") { Field(Date, format: :unix); attr_reader :d } }.to raise_error(DefinitionError, /:unix is for Time fields, not Date/)
      expect { dto("TBad3") { Field(Time, format: "%H:%M"); attr_reader :t } }.to raise_error(DefinitionError, /cannot read a whole Time/)
      expect { dto("TBad4") { Field(Date, format: "%m/%d"); attr_reader :d } }.to raise_error(DefinitionError, /cannot read a whole Date/)
      expect { dto("TBad5") { Field(Time, format: "%d/%m/%Y %I:%M"); attr_reader :t } }.to raise_error(DefinitionError, /12-hour clock/)
      expect { dto("TBad6") { Field(Time, format: :iso); attr_reader :t } }.to raise_error(DefinitionError, /unknown format :iso/)
      expect { dto("TBad7") { Field(Date, ge: Time.utc(2020)); attr_reader :d } }.to raise_error(DefinitionError, /ge: must be a Date/)
      expect { dto("TBad8") { Field(Time, default: "2026-01-01T00:00:00Z"); attr_reader :t } }.to raise_error(DefinitionError, /default: must be a Time/)
      expect { dto("TBad9") { Field(List[Time], format: :unix); attr_reader :t } }.to raise_error(DefinitionError, /applies to the items/)
      expect { dto("TBad10") { Field(Time, in: [Time.utc(2020)]); attr_reader :t } }.to raise_error(DefinitionError, /in: is not a constraint of Time/)
    end

    it "reads the text alone: whitespace before or after it is an error in every format" do
      padded = dto("TPadded") do
        Field(Date); attr_reader :day
        Field(Time); attr_reader :at
        Field(Time, format: :httpdate); attr_reader :http
        Field(Time, format: :rfc2822); attr_reader :mail
        Field(Time, format: :unix); attr_reader :unix
        Field(Date, format: "%d %m %Y"); attr_reader :pattern
      end
      input = { "day" => "2024-02-29", "at" => "2024-02-29T10:00:00Z", "http" => "Mon, 01 Jan 2024 10:00:00 GMT",
                "mail" => "Mon, 01 Jan 2024 10:00:00 +0000", "unix" => "1700000000", "pattern" => "01 02 2024" }
      expect(padded.validate(input)).to be_an_instance_of(padded)
      ["\n", " ", "\t", "   ", "\r\n"].each do |space|
        [->(text) { text + space }, ->(text) { space + text }].each do |pad|
          expect(padded.validate(input.transform_values(&pad)).errors.map(&:path)).to eq(input.keys.map { |key| [key.to_sym] }), space.inspect
        end
      end
    end
  end
end

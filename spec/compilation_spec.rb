# frozen_string_literal: true

# Compiling on first use, seen from other threads: an entry point that compilation installs
# before it finishes waits for it, and a compiled class's entry points never take the lock.
RSpec.describe "Compilation on first use" do
  let(:lock) { Adornment::Model::Compilation::LOCK }

  # Runs `first` (which compiles the class) in a thread held inside compilation, right after the
  # engine installed its methods; meanwhile `second` runs in another thread. Returns both values.
  def during_compilation(first, second)
    inside = Queue.new
    release = Queue.new
    allow(Adornment::Model::Engine).to receive(:check_installed!).and_wrap_original do |original, *args|
      inside << true
      release.pop
      original.call(*args)
    end
    compiling = Thread.new { first.call }
    inside.pop
    other = Thread.new { second.call }
    Thread.pass until other.status == "sleep" || !other.alive? # waiting for the lock, or done
    release << true
    [compiling.value, other.value]
  end

  %i[codegen plain].each do |engine|
    context "with the #{engine} engine" do
      it "lets validate_json called while the class compiles wait for it" do
        klass = dto("Racing", engine: engine) do
          Field Integer
          attr_reader :id
        end
        first, second = during_compilation(-> { klass.validate("id" => 1) }, -> { klass.validate_json('{"id":2}') })
        expect([first.id, second.id]).to eq([1, 2])
      end

      it "never runs the parent's validate_json code for a subclass that is compiling" do
        parent = dto("RacingParent", engine: engine) do
          Field Integer
          attr_reader :id
        end
        parent.validate("id" => 1)
        child = Class.new(parent) do
          Field String
          attr_reader :name
        end
        stub_const("RacingChild", child)
        _, second = during_compilation(-> { child.validate("id" => 1, "name" => "a") }, -> { child.validate_json('{"id":2,"name":"b"}') })
        expect([second.class, second.id, second.name]).to eq([child, 2, "b"])
      end

      it "keys a symbol-keyed class's validate_json input by Symbol while it compiles" do
        klass = dto("RacingSymbols", engine: engine, keys: :symbol) do
          Field Integer
          attr_reader :id
        end
        _, second = during_compilation(-> { klass.validate(id: 1) }, -> { klass.validate_json('{"id":2}') })
        expect(second.id).to eq(2)
      end

      it "takes no lock in validate_to_h once its first call compiled it" do
        klass = dto("Unlocked", engine: engine) do
          Field Integer
          attr_reader :id
        end
        expect(klass.validate_to_h("id" => 1)).to eq(id: 1)
        allow(lock).to receive(:synchronize).and_call_original
        3.times { klass.validate_to_h("id" => 2) }
        expect(lock).not_to have_received(:synchronize)
      end
    end
  end
end

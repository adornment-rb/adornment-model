# frozen_string_literal: true

# Golden generated source (spec/golden_spec.rb): a refactoring of the compiler must leave every
# generated method byte for byte as it was. With MODEL_GOLDEN_OUT=<file>, every compiled
# class's source (its validators for String keys, then for Symbol keys), and every value validator's, is recorded under the
# example that compiled it (its id and the order within it), and after the suite under
# "benchmarks/profiles" for the benchmark profiles' classes. The run is made deterministic by GOLDEN_ENV (fixed seeds, smaller random sizes).
#
# The same run records what the rules engine generates ({RULES_FILE}): for every class compiled with
# `engine: :rules`, the source of each kind of method it can get, and of each casing compiled on it.
module Golden
  # Gzipped (576 classes, ~4 MB of text): `rake golden` writes it, spec/golden_spec.rb reads it.
  FILE = File.expand_path("../golden/generated_sources.txt.gz", __dir__)
  # The rules engine's methods, in the same format (`rake golden` writes both).
  RULES_FILE = File.expand_path("../golden/rules_sources.txt.gz", __dir__)
  # One method of each kind the rules engine writes: Hash keys, JSON, Symbol keys, a written Hash, an object.
  RULES_METHODS = %i[__model_validate_str __model_json_str __model_validate_sym __model_validate_to_h_str __model_validate_attributes].freeze
  # The environment of the recording run (its random classes depend on it).
  ENV_VARS = { "SEED" => "1", "SCHEMAS" => "40", "INPUTS" => "12", "FUZZ" => "40" }.freeze
  # rspec arguments of the recording run.
  ARGS = ["--seed", "1", "--exclude-pattern", "spec/{golden_spec,golden_fixtures_spec}.rb"].freeze
  HEADER = "=== "

  class << self
    attr_accessor :key

    # Runs the recording (a separate rspec process) and returns its text.
    # @return [Array(String, String, String)] the recorded text, the run's output, and the rules engine's text
    def run
      require "open3"
      require "tmpdir"
      Dir.mktmpdir do |dir|
        out = File.join(dir, "sources.txt")
        rspec = Gem.bin_path("rspec-core", "rspec")
        output, status = Open3.capture2e(ENV_VARS.merge("MODEL_GOLDEN_OUT" => out), RbConfig.ruby, rspec, *ARGS,
                                         chdir: File.expand_path("../..", __dir__))
        raise "the recording run failed:\n#{output.lines.last(30).join}" unless status.success? && File.exist?(out)

        [File.read(out), output, File.read("#{out}.rules")]
      end
    end

    def entries = @entries ||= []

    def rules_entries = @rules_entries ||= []
    def rules_lists = @rules_lists ||= {}.compare_by_identity

    def record(source, entries = self.entries)
      count = entries.count { |key, _, _| key == self.key }
      entries << [self.key, count, source]
    end

    # @return [String] the file format: "=== <key> #<n>\n<source>" per class, in recording order
    def render(entries) = entries.map { |key, n, source| "#{HEADER}#{key} ##{n}\n#{source}" }.join

    # @return [Array<Array(String, String)>] [header, source] pairs
    def parse(text)
      text.split(/^(?=#{HEADER})/).map do |chunk|
        header, source = chunk.split("\n", 2)
        [header.delete_prefix(HEADER), source]
      end
    end

    # The benchmark profiles' classes (nested ones too: compiling records them).
    def record_profiles
      require "json"
      Dir[File.expand_path("../../benchmarks/profiles/*.rb", __dir__)].sort.each { |f| require f }
      self.key = "benchmarks/profiles"
      Profiles::Flat.model_classes
      [Profiles::Defaults, Profiles::Nested, Profiles::Array1000].each(&:model_class)
      with_engine(:rules) do
        Profiles::Flat.model_classes
        [Profiles::Defaults, Profiles::Nested, Profiles::Array1000].each(&:model_class)
      end
    end

    def with_engine(engine)
      default = Adornment::Model.default_engine
      Adornment::Model.default_engine = engine
      yield
    ensure
      Adornment::Model.default_engine = default
    end
  end

  # The validators of both key styles, whichever the class declares and whether or not the other is
  # generated yet.
  # @return [String]
  def self.source(klass, ir = klass.schema)
    codegen = Adornment::Model::Engines::Codegen
    %i[str sym].map { |name| codegen::Compiler.new(klass, ir, codegen::Part.fetch(name)).render }.join
  end

  # Records after the compiler installed the class's methods.
  module Recorder
    def install(klass, ir)
      super
      Golden.record(Golden.source(klass, ir))
    end
  end

  # What the rules engine writes for a class, whether or not the methods are generated yet.
  # @param names [Array<Symbol>] the methods
  # @return [String]
  def self.rules_source(klass, ir, names)
    rules = Adornment::Model::Engines::Rules
    names.map { |name| "# #{name}\n#{rules::Compiler.new(klass, ir, rules::Entry.fetch(name)).source}" }.join
  end

  # Records after the rules engine installed the class's methods, or a casing's.
  module RulesRecorder
    def install(klass, ir)
      super
      Golden.record(Golden.rules_source(klass, ir, Golden::RULES_METHODS), Golden.rules_entries)
    end

    def install_casing(klass, ir, casing)
      super
      own = Golden.rules_source(klass, ir, [:"__model_validate_str_#{casing}", :"__model_json_str_#{casing}"])
      written = Golden.rules_source(klass, klass.schema, [:"__model_validate_to_wire_#{casing}", :"__model_validate_attributes_to_wire_#{casing}"])
      Golden.record(own + written, Golden.rules_entries)
    end
  end

  # The same for the method of a class that reads a list of it: once for each.
  module RulesListRecorder
    def source(name, klass, entry)
      super.tap do |source|
        seen = (Golden.rules_lists[klass] ||= [])
        Golden.record("# #{name}\n#{source}", Golden.rules_entries) unless seen.include?(name)
        seen << name
      end
    end
  end

  # The same for the validators of values outside any class (a TypeAdapter's, an AnyOf member's).
  module ValueRecorder
    def build(...)
      super.tap { Golden.record(new(...).render) }
    end
  end
end

if (out = ENV["MODEL_GOLDEN_OUT"])
  Adornment::Model::Engines::Codegen::Compiler.singleton_class.prepend(Golden::Recorder)
  Adornment::Model::Engines::Codegen::ValueCompiler.singleton_class.prepend(Golden::ValueRecorder)
  Adornment::Model::Engines::Rules::Engine.singleton_class.prepend(Golden::RulesRecorder)
  Adornment::Model::Engines::Rules::ModelList.singleton_class.prepend(Golden::RulesListRecorder)
  RSpec.configure do |config|
    config.around do |example|
      Golden.key = example.id
      example.run
    ensure
      Golden.key = "(outside examples)"
    end
    config.after(:suite) do
      Golden.record_profiles
      File.write(out, Golden.render(Golden.entries))
      File.write("#{out}.rules", Golden.render(Golden.rules_entries))
    end
  end
end

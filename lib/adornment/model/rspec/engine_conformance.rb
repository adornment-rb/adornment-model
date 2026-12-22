# frozen_string_literal: true

require "rspec/core"
require "adornment/model"

module Adornment
  module Model
    # The conformance suite: the one definition of what an engine must do, as RSpec shared
    # examples. Every engine runs all of it:
    #
    #   require "adornment/model/rspec/engine_conformance"
    #
    #   RSpec.describe "my engine" do
    #     it_behaves_like "an adornment-model engine", :mine
    #   end
    #
    # Each topic (conformance/*.rb) runs in its own context with {Model.default_engine} set to the
    # engine. An example whose classes use a feature the engine does not support
    # (`IR[:features] - SUPPORTS`) is skipped, naming the features: the suite is filtered by
    # SUPPORTS, never edited per engine.
    module Conformance
      # The topics, in the order they run.
      TOPICS = ["validation (flat scalars)", "type checks", "optional fields and defaults", "nested DTOs", "lists",
                "recursive classes and max_depth", "nullable types (Optional)", "any values (Any)", "maps (Map, Key)", "times and dates (Time, Date)", "validate_json", "error records (type, ctx, input)", "serialization (to_h)", "custom validators",
                "inheritance", "robustness", "input-value fuzz",
                "names outside Ruby (key:)", "fields told apart when not sent (Unset)", "one of several types (AnyOf)",
                "key casing (cased)", "application objects (validate_attributes)", "a class's own entry points"].freeze

      # What the examples call.
      module Helpers
        # A named class whose body is evaluated in a block. Block bodies resolve constants
        # lexically, so write `Adornment::Model::Boolean` there (a keyword `class` body can say
        # `Boolean`).
        def dto(name = "TestDTO", **config, &body)
          klass = Class.new
          stub_const(name, klass)
          klass.include(Adornment::Model[**config])
          klass.class_eval(&body) if body
          klass
        end

        # @return [Hash{Array => Symbol}] path => code, from {Failure#to_h} (the first error per path)
        def codes(failure) = failure.to_h.transform_values(&:code)

        # @return [Array<Array(Array, Symbol)>] the error list as [path, code] pairs, in order
        def error_list(failure) = failure.errors.map { |e| [e.path, e.code] }
      end

      # The suite's own `dto`: an example whose class uses a feature the engine lacks is skipped.
      module Filtering
        def dto(...) = super.tap { |klass| skip_unsupported(klass) }

        private

        # Skips the example when the class's engine lacks a feature the class uses. Only for an
        # engine that supports less than every feature; a declaration that cannot compile is left
        # for the example to see.
        def skip_unsupported(klass)
          name = Engine.resolve(klass)
          supports = Engine.fetch(name)::SUPPORTS
          return if (IR::FEATURES - supports).empty?

          missing = IR.build(klass, warn: false)[:features] - supports
          skip("engine #{name.inspect} does not support #{missing.map(&:inspect).join(', ')}") unless missing.empty?
        rescue DefinitionError
          nil
        end
      end
    end
  end
end

Dir[File.join(__dir__, "conformance", "*.rb")].each { |file| require file }

RSpec.shared_examples "an adornment-model engine" do |engine|
  include Adornment::Model::Conformance::Helpers
  include Adornment::Model::Conformance::Filtering

  around do |example|
    previous = Adornment::Model.default_engine
    Adornment::Model.default_engine = engine
    example.run
  ensure
    Adornment::Model.default_engine = previous
  end

  Adornment::Model::Conformance::TOPICS.each do |topic|
    context(topic) { include_examples "adornment-model conformance: #{topic}" }
  end
end

# frozen_string_literal: true

require "adornment/model"

LIB = File.expand_path("../lib", __dir__)
abort "spec_helper: adornment-model was not loaded from #{LIB}" unless $LOADED_FEATURES.any? { |f| f.start_with?(LIB) }

Model = Adornment::Model
# Class bodies written as blocks resolve constants lexically: the gem's own specs say List, AnyOf and
# Optional.
List = Adornment::Model::List
Map = Adornment::Model::Map
Key = Adornment::Model::Key
Any = Adornment::Model::Any
AnyOf = Adornment::Model::AnyOf
Optional = Adornment::Model::Optional
Boolean = Adornment::Model::Boolean

require_relative "support/golden"

require "adornment/model/rspec/engine_conformance"

# dto, codes and error_list: Adornment::Model::Conformance::Helpers.
module ModelHelpers
  # Objects allocated per call of the block: the mean of `calls` calls, after enough warmup calls
  # for YJIT to have compiled the code (compiling can allocate), rounded: a call allocates whole
  # objects, and the process now and then allocates one object of its own during the window.
  def allocations(warmup: 1_000, calls: 100)
    warmup.times { yield }
    GC.disable
    before = GC.stat(:total_allocated_objects)
    calls.times { yield }
    (GC.stat(:total_allocated_objects) - before).fdiv(calls).round
  ensure
    GC.enable
  end
end

RSpec.configure do |config|
  config.include Adornment::Model::Conformance::Helpers
  config.include ModelHelpers
  config.disable_monkey_patching!
  config.order = :random
  config.expect_with(:rspec) { |c| c.syntax = :expect }

  # A declaration left pending by an example that raised would be reported by the next example's
  # first declaration on another owner.
  config.after do
    Adornment.verify_all!(lint: false)
  rescue Adornment::LeftoverAnnotations
    nil
  end
end

# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # The generated source's ERB templates (templates/*.rb.erb), each compiled into a method of
        # this class: `validator.rb.erb` becomes `render_validator(v)`, the partial `_checks.rb.erb`
        # becomes `render__checks(c)`. Templates do layout only: every value they print comes from a
        # view ({Views}), built by the {Compiler}.
        #
        # The templates (and ERB itself) are loaded when the first class compiles, not when the gem
        # is required: {.instance} compiles them once, under a lock.
        # @api private
        class Renderer
          # Template => the name of its one parameter, a view.
          TEMPLATES = { "source" => "s", "validator" => "v", "field" => "f", "_missing" => "m", "_checks" => "c", "_nested_call" => "n", "_list_dto" => "l", "_list_list" => "l",
                        "_list_scalar" => "l", "_custom_validators" => "c", "_map" => "m", "_value" => "v" }.freeze
          LOCK = Mutex.new
          private_constant :LOCK

          class << self
            # @return [Renderer] the renderer, its templates compiled on the first call (thread-safe:
            #   once set, it is read without the lock)
            def instance
              @instance || LOCK.synchronize { @instance ||= compile_templates }
            end

            private

            def compile_templates
              require "erb"
              TEMPLATES.each do |name, param|
                path = File.join(__dir__, "templates", "#{name}.rb.erb")
                ERB.new(File.read(path, encoding: Encoding::UTF_8), trim_mode: "-").def_method(self, "render_#{name}(#{param})", path)
              end
              new.freeze
            end
          end

          # `code` shifted right by `levels` levels of two spaces; empty lines stay empty. The one
          # place generated code is indented: a partial placed inside an indented block.
          def indent(code, levels) = code.gsub(/^(?=.)/, "  " * levels)
        end
      end
    end
  end
end

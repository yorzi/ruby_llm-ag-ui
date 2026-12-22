# frozen_string_literal: true

module RubyLLM
  module AgUI
    # Internal adapter that sends what a chat reports to one run's mapper.
    module ChatCallbacks # :nodoc:
      module_function

      # +project+ takes a block that returns events and writes them in order,
      # under the run's lock. A chat that never falls back to another model does
      # not have to respond to #before_fallback.
      def attach(chat, mapper, project, progress:)
        chat.before_tool_call { |tool_call| project.call { mapper.before_tool_call(tool_call) } }
        chat.after_message { |message| project.call { mapper.message(message) } }
        chat.before_fallback { project.call { mapper.fallback } } if chat.respond_to?(:before_fallback)
        return unless progress

        chat.after_tool_progress { |tool_call, value| project.call { mapper.tool_progress(tool_call, value) } }
      end
    end
  end
end

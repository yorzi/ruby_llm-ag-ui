# frozen_string_literal: true

module RubyLLM
  module AgUI
    # Internal projection of a local RubyLLM 2.2 Tool#ask.
    class ToolQuestion # :nodoc:
      def self.pending(chat)
        chat.pending_questions.reject(&:approval?).map { |question| new(question) }
      end

      def initialize(question)
        @question = question
        @call = question.tool_call
      end

      def interrupt(expiry)
        Interrupt.create(tool_call_id: @call.id, arguments_digest: Canonical.digest(@call.arguments),
                         expires_at: expiry, message: @question.message, reason: 'input_required',
                         question_id: @question.id, response_schema: schema)
      end

      def matches?(saved)
        @question.id == saved.question_id && @call.id == saved.tool_call_id &&
          Canonical.digest(@call.arguments) == saved.arguments_digest &&
          @question.message == saved.message && schema == saved.response_schema
      rescue UnsupportedRunStateError
        false
      end

      def validate!(value)
        raise ResumeRejectedError unless schema.fetch('enum').include?(value)

        # RubyLLM validates without recording the response.
        @question.response_to(value, {})
      rescue ArgumentError
        raise ResumeRejectedError, 'invalid question response'
      end

      private

      def schema
        field = @question.fields.first
        raise UnsupportedRunStateError unless @question.key.to_s.start_with?('ask_')
        raise UnsupportedRunStateError unless @question.fields.one? && field.name.to_s == 'answer' && field.choices

        { 'type' => 'string', 'enum' => field.choices }
      end
    end
  end
end

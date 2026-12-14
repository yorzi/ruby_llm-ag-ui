# frozen_string_literal: true

module RubyLLM
  module AgUI
    # Internal projection of a local RubyLLM 2.2 Tool#ask.
    class ToolQuestion # :nodoc:
      def self.pending(chat)
        chat.pending_questions.reject(&:approval?).map { |question| new(question) }
      end

      # Whether the chat still waits on the saved prompt. The host can settle a
      # question through RubyLLM, or clear the chat, without this adapter.
      def self.waiting?(chat, saved)
        chat.pending_questions.any? { |question| question.id == saved.question_id }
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
        raise ResumeRejectedError, 'invalid question response' unless valid?(value)

        # RubyLLM validates without recording the response.
        @question.response_to(value, {})
      rescue ArgumentError
        raise ResumeRejectedError, 'invalid question response'
      end

      private

      def schema
        fields = @question.fields
        raise UnsupportedRunStateError if fields.empty? || !@question.key.to_s.start_with?('ask_')
        return property(fields.first) if fields.one? && fields.first.name == :answer

        form(fields)
      end

      def form(fields)
        { 'type' => 'object', 'additionalProperties' => false,
          'required' => fields.select(&:required?).map { |field| field.name.to_s },
          'properties' => fields.to_h { |field| [field.name.to_s, property(field)] } }
      end

      def property(field)
        raise UnsupportedRunStateError unless %w[string integer number boolean].include?(field.type)

        { 'type' => field.type, 'title' => field.title, 'description' => field.description,
          'default' => field.default, 'enum' => field.choices, 'oneOf' => labels(field) }.compact
      end

      # The labels of a Hash of choices, which RubyLLM keeps from 2.2.3. The
      # enum stays beside them for clients that read only the values.
      def labels(field)
        titles = field.choice_titles if field.respond_to?(:choice_titles)
        return unless titles&.any? { |value, title| value != title }

        titles.map { |value, title| { 'const' => value, 'title' => title } }
      end

      def valid?(value)
        expected = schema
        return scalar?(expected, value) unless expected['type'] == 'object'
        return false unless value.is_a?(Hash) && (expected.fetch('required') - value.keys).empty?

        fields = expected.fetch('properties')
        value.all? { |key, answer| fields.key?(key) && scalar?(fields[key], answer) }
      end

      def scalar?(expected, value)
        return false if expected['enum'] && !expected['enum'].include?(value)

        typed?(expected.fetch('type'), value)
      end

      def typed?(type, value)
        case type
        when 'string' then value.is_a?(String)
        when 'integer' then value.is_a?(Integer)
        when 'number' then value.is_a?(Numeric) && value.finite?
        when 'boolean' then [true, false].include?(value)
        end
      end
    end
  end
end

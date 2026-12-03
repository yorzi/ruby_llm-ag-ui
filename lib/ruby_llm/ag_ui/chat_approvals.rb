# frozen_string_literal: true

module RubyLLM
  module AgUI
    # Internal adapter for RubyLLM's approval APIs across the 2.1 and 2.2 lines.
    module ChatApprovals # :nodoc:
      module_function

      def pending(chat, previous_ids: [])
        return chat.pending_approvals unless chat.respond_to?(:pending_questions)

        calls = approval_calls(chat)
        return calls unless chat.respond_to?(:find_tool_call) && chat.respond_to?(:to_llm)

        missing = previous_ids - calls.map(&:id)
        calls + missing.filter_map { |id| unmarked_call(chat, id) }
      end

      def approval_calls(chat)
        chat.pending_questions.filter_map { |question| question.tool_call if question.approval? }
      end

      # RubyLLM 2.1 left persisted approval markers nil. Confirm the old
      # interrupt against both the scoped database row and the host's tools.
      def unmarked_call(chat, id)
        row = chat.find_tool_call(id)
        return unless row && row.approval.nil? && row.result_id.nil?

        call = approval_calls(chat.to_llm).find { |pending| pending.id == id }
        call if call && Canonical.digest(call.arguments) == Canonical.digest(row.arguments)
      end

      def interrupts(calls, expires_at:)
        raise UnsupportedRunStateError if calls.empty?

        calls.map do |call|
          Interrupt.create(tool_call_id: call.id, arguments_digest: Canonical.digest(call.arguments),
                           expires_at: expires_at, message: "Approve the #{call.name} tool call?")
        end
      end

      def deny(chat, call_id)
        if chat.respond_to?(:pending_questions)
          chat.decline(call_id)
        else
          chat.deny(call_id)
        end
      end
    end
  end
end

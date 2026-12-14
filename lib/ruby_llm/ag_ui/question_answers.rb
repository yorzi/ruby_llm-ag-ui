# frozen_string_literal: true

module RubyLLM
  module AgUI
    # Validate every question before reserving a reply or touching the chat.
    class QuestionAnswers # :nodoc:
      def initialize(chat, source, entries)
        @chat = chat
        @source = source
        @entries = entries
      end

      def plan(now)
        pending = @source.pending_interrupts
        unless pending.map(&:id).sort == @entries.map(&:interrupt_id).sort
          raise ResumeRejectedError, 'answer each pending question once'
        end

        prompts = ToolQuestion.pending(@chat)
        @decisions = @entries.to_h { |entry| decision(entry, prompts, now) }
        self
      end

      def apply(store, now)
        plan(now)
        Persistence.write { store.redeem_questions(source: @source, decisions: @decisions, now: now) }
        @entries.each do |entry|
          id = @source.interrupt(entry.interrupt_id).question_id
          entry.resolved? ? @chat.answer(id, entry.payload) : @chat.decline(id)
        end
      end

      private

      def check_status!(saved, entry, now)
        raise ResumeRejectedError, 'question expired' if entry.resolved? && saved.expired?(now)
        raise ResumeRejectedError, 'decline without a payload' if entry.cancelled? && !entry.payload.nil?
      end

      def decision(entry, prompts, now)
        saved = @source.interrupt(entry.interrupt_id)
        check_status!(saved, entry, now)

        prompt = prompts.find { |item| item.matches?(saved) }
        raise ResumeRejectedError, 'question changed' unless prompt

        prompt.validate!(entry.payload) if entry.resolved?
        [saved.id, entry.resolved? ? Interrupt::ANSWERED : Interrupt::CANCELLED]
      end
    end
  end
end

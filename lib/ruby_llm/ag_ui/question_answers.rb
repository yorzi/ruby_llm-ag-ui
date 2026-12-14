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
        @entries.each { |entry| settle(@source.interrupt(entry.interrupt_id), entry) }
      end

      private

      def settle(saved, entry)
        return @chat.answer(saved.question_id, entry.payload) if entry.resolved?

        @chat.decline(saved.question_id) if ToolQuestion.waiting?(@chat, saved)
      end

      def check_status!(saved, entry, now)
        raise ResumeRejectedError, 'question expired' if entry.resolved? && saved.expired?(now)
        raise ResumeRejectedError, 'decline without a payload' if entry.cancelled? && !entry.payload.nil?
      end

      def decision(entry, prompts, now)
        saved = @source.interrupt(entry.interrupt_id)
        check_status!(saved, entry, now)
        # Abandoning a prompt grants nothing, so it needs no match on the chat.
        return [saved.id, Interrupt::CANCELLED] unless entry.resolved?

        prompt = prompts.find { |item| item.matches?(saved) }
        raise ResumeRejectedError, 'question changed' unless prompt

        prompt.validate!(entry.payload)
        [saved.id, Interrupt::ANSWERED]
      end
    end
  end
end

# frozen_string_literal: true

module RubyLLM
  module AgUI
    module Store
      # Optional capability for stores with an atomic revision check in #save.
      module QuestionRedemption
        # Record a complete set of answers with one conditional write. Keep
        # the supplied values on the chat, outside the interrupt record.
        def redeem_questions(source:, decisions:, now:)
          validate_questions!(source, decisions)
          updated = source.pending_interrupts.reduce(source) do |record, prompt|
            decision = decisions.fetch(prompt.id)
            raise ResumeRejectedError, 'question expired' if decision != Interrupt::CANCELLED && prompt.expired?(now)

            record.replace_interrupt(prompt.decide(decision, now: now), now: now)
          end
          save(updated)
        rescue StaleRecordError
          raise ResumeRejectedError, 'question already answered'
        end

        private

        def current_question_run?(source)
          latest = latest_interrupted(scope: source.scope, thread_id: source.thread_id)
          latest&.run_id == source.run_id && latest.revision == source.revision
        end

        def validate_questions!(source, decisions)
          pending = source.pending_interrupts
          raise ResumeRejectedError unless current_question_run?(source)
          raise ResumeRejectedError unless pending.any? && pending.all?(&:question?)
          raise ResumeRejectedError unless pending.map(&:id).sort == decisions.keys.sort
        end
      end
    end
  end
end

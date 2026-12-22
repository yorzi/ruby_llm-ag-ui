# frozen_string_literal: true

module RubyLLM
  module AgUI
    # Reads what a person decided from the resume entry answering an approval.
    #
    # AG-UI says "answered" with `resolved` and puts the answer in the payload,
    # so a refusal arrives as a resolved entry too. Reading the status alone
    # would run the tool the person just refused. A payload that is neither a
    # clear yes nor a clear no is refused, because a guess could run the tool.
    module ApprovalAnswer # :nodoc:
      SCHEMA = Immutable.copy(
        { 'type' => 'object', 'properties' => { 'approved' => { 'type' => 'boolean' } }, 'required' => ['approved'] }
      )

      # AG-UI's member for approving a call with other arguments. The interrupt
      # approves the recorded arguments only, so the edit cannot be honored.
      EDITED_ARGUMENTS = 'editedArgs'

      module_function

      # An entry without a payload approves: that is the documented short form.
      def decision(entry)
        return Interrupt::CANCELLED unless entry.resolved?

        case approved(entry.payload)
        when true, nil then Interrupt::APPROVED
        when false then Interrupt::DENIED
        else raise ResumeRejectedError, "answer interrupt #{entry.interrupt_id} with approved: true or false"
        end
      end

      def approved(payload)
        return payload unless payload.is_a?(Hash)
        return :unreadable if payload.key?(EDITED_ARGUMENTS) || payload['approved'].nil?

        payload['approved']
      end
      private_class_method :approved
    end
  end
end

# frozen_string_literal: true

# Older adapters hashed false as an omitted value. Exercise that upgrade separately.
module UpgradeInputs
  def input(thread, run, resume: [])
    RubyLLM::AgUI::Input.parse({ 'threadId' => thread, 'runId' => run, 'messages' => [], 'resume' => resume })
  end

  def boolean_input(key)
    RubyLLM::AgUI::Input.parse({ 'threadId' => key, 'runId' => 'old', 'messages' => [], key => false })
  end

  def seed_booleans
    %w[state forwardedProps].each do |key|
      boolean, = stream(FakeChat.new { |fake| fake.stream(content: 'old result') }, boolean_input(key))
      abort 'boolean baseline did not succeed' unless boolean.succeeded?
    end
  end

  def verify_boolean(key)
    identity = { scope: 'actor:upgrade', thread_id: key, run_id: 'old' }
    original = store.find(**identity)
    request = boolean_input(key)
    abort 'lost false value' unless request.to_h.fetch(key) == false

    verify_retry(original, request)
    abort 'boolean record changed' unless store.find(**identity).to_h == original.to_h
  end

  def verify_retry(original, request)
    chat = FakeChat.new { abort 'boolean retry executed a provider turn' }
    if original.digest == request.digest
      assert_replay(stream(chat, request).last)
    else
      expect_conflict(chat, request)
    end
  end

  def expect_conflict(chat, request)
    stream(chat, request)
    abort 'ambiguous boolean retry accepted'
  rescue RubyLLM::AgUI::RunConflictError => e
    abort 'wrong conflict status' unless e.http_status == 409
    puts "UPGRADE_CONFLICT_PASS: #{request.thread_id} false"
  end
end

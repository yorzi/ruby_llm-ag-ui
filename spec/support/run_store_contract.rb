# frozen_string_literal: true

RSpec.shared_examples 'versioned run storage' do
  def reserve_record
    store.reserve(scope: 'actor:1', thread_id: 't', run_id: 'r', digest: 'd').record
  end

  def stored_record
    store.find(scope: 'actor:1', thread_id: 't', run_id: 'r')
  end

  it 'restores the schema, permits expired abandonment only and refuses stale redemption' do
    now = Time.utc(2026, 12, 14)
    question = RubyLLM::AgUI::Interrupt.create(tool_call_id: 'call', arguments_digest: 'digest', expires_at: now,
                                               reason: 'input_required', question_id: 'call/q',
                                               response_schema: { 'type' => 'string', 'enum' => %w[cup plate] })
    store.save(reserve_record.start(now: now).interrupted([question], now: now))
    source = stored_record
    restored = source.pending_interrupts.first
    expect(restored.question_id).to eq('call/q')
    expect(restored.to_protocol.as_json['responseSchema']).to eq(question.response_schema)
    expect(restored.to_h).not_to have_key('questionId')
    attempt = ->(decision) { store.redeem_questions(source: source, decisions: { question.id => decision }, now: now) }
    expect { attempt.call(:answered) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    attempt.call(:cancelled)
    expect(stored_record.interrupts.first).to be_cancelled
    expect { attempt.call(:cancelled) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    expect(stored_record.revision).to eq(source.revision + 1)
  end

  it 'lets an expired approval be abandoned once, but never approved or denied' do
    now = Time.utc(2026, 12, 14)
    approval = RubyLLM::AgUI::Interrupt.create(tool_call_id: 'call', arguments_digest: 'digest', expires_at: now)
    store.save(reserve_record.start(now: now).interrupted([approval], now: now))
    redeem = lambda do |decision|
      store.redeem_interrupt(scope: 'actor:1', thread_id: 't', interrupt_id: approval.id, decision: decision, now: now)
    end

    %i[approved denied].each do |decision|
      expect { redeem.call(decision) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError, /expired/)
    end
    expect(redeem.call(:cancelled)).not_to be_replayed
    expect(stored_record.interrupts.first).to be_cancelled
    expect(redeem.call(:cancelled)).to be_replayed
  end

  it 'retains its identity when the caller later edits reservation arguments' do
    arguments = { scope: +'actor:1', thread_id: +'t', run_id: +'r', digest: +'d' }
    record = store.reserve(**arguments).record
    arguments.each_value { |value| value.replace('changed') }
    expect(stored_record).to have_attributes(scope: 'actor:1', thread_id: 't', run_id: 'r', digest: 'd')
    expect(store.latest_run(scope: 'actor:1', thread_id: 't')).to have_attributes(run_id: 'r', digest: 'd')
    expect(record.digest).to eq('d')
  end

  it 'keeps snapshots and failures isolated from callers and loaded records' do
    snapshot = { 'items' => ['original'] }
    failure = { 'code' => +'safe_code', 'message' => +'Safe message' }
    started = store.save(reserve_record.start(now: Time.now, snapshot: snapshot))
    finished = store.save(started.finish(:failed, now: Time.now, failure: failure))
    snapshot['items'] << 'changed'
    failure['code'].replace('changed')
    expect(stored_record.snapshot).to eq('items' => ['original'])
    expect(stored_record.failure['code']).to eq('safe_code')
    expect { finished.snapshot['items'] << 'changed' }.to raise_error(FrozenError)
    expect { finished.failure['code'].replace('changed') }.to raise_error(FrozenError)
  end

  it 'rejects an old worker snapshot after another writer finishes' do
    old = store.save(reserve_record.start(now: Time.now))
    store.save(old.finish(:cancelled, now: Time.now))

    expect { store.save(old.finish(:succeeded, now: Time.now)) }
      .to raise_error(RubyLLM::AgUI::RunConflictError)
    expect(stored_record).to be_cancelled
  end

  it 'requires callers to retain the new record returned by save' do
    old = reserve_record
    current = store.save(old.start(now: Time.now))

    expect(current.revision).to eq(old.revision + 1)
    expect { store.save(old.start(now: Time.now)) }.to raise_error(RubyLLM::AgUI::RunConflictError)
  end

  it 'recovers an observed non-terminal run without releasing its identity' do
    old = store.save(reserve_record.start(now: Time.now))
    recovered = store.recover(old)

    expect(recovered).to be_failed
    expect(recovered.failure).to include('code' => 'worker_lost')
    expect(store.reserve(scope: 'actor:1', thread_id: 't', run_id: 'r', digest: 'd')).to be_attached
    expect { store.save(old.finish(:succeeded, now: Time.now)) }
      .to raise_error(RubyLLM::AgUI::RunConflictError)
    expect(stored_record.failure).to eq(recovered.failure)
  end

  it 'does not recover a run that advanced since the host inspected it' do
    old = reserve_record
    store.save(old.start(now: Time.now))

    expect { store.recover(old) }.to raise_error(RubyLLM::AgUI::RunConflictError)
    expect(stored_record).to be_started
  end

  it 'does not replace a completed outcome with worker loss' do
    completed = store.save(reserve_record.finish(:succeeded, now: Time.now))

    expect { store.recover(completed) }.to raise_error(RubyLLM::AgUI::RunConflictError)
    expect(stored_record).to be_succeeded
  end

  it 'loads pre-0.3 JSON records without a revision field' do
    legacy = reserve_record.to_storage.except('revision')
    restored = RubyLLM::AgUI::RunRecord.from_storage(legacy)

    expect(restored.revision).to eq(0)
    expect(store.save(restored.start(now: Time.now))).to be_started
  end

  it 'disables callbacks even when a stale producer cannot save its outcome' do
    turns = 0
    storage = store
    first_input = RubyLLM::AgUI::Input.parse({ 'threadId' => 't', 'runId' => 'r', 'messages' => [] })
    chat = FakeChat.new do |fake|
      turns += 1
      fake.stream(content: 'hello')
      fake.call_tool(id: "c#{turns}", name: 'fixture', arguments: {})
      storage.recover(storage.find(scope: 'actor:1', thread_id: 't', run_id: 'r')) if turns == 1
    end
    output = StringIO.new
    first = RubyLLM::AgUI::Run.new(chat: chat, input: first_input, scope: 'actor:1', store: store)
    expect { first.stream(to: output) }.to raise_error(RubyLLM::AgUI::RunConflictError)
    prefix = output.string.dup
    second_input = RubyLLM::AgUI::Input.parse({ 'threadId' => 't', 'runId' => 'r2', 'messages' => [] })

    RubyLLM::AgUI::Run.new(chat: chat, input: second_input, scope: 'actor:1', store: store).stream(to: StringIO.new)

    expect(output.string).to eq(prefix)
    expect(stored_record.failure).to include('code' => 'worker_lost')
  end
end

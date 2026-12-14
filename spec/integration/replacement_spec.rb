# frozen_string_literal: true

require_relative '../../examples/client/demo_chat'

RSpec.describe 'Replacement order demo', if: RubyLLM::Chat.method_defined?(:pending_questions) do
  let(:store) { RubyLLM::AgUI::Store::MemoryStore.new }
  let(:chat) { AgUiDemo::ReplacementChat.new }

  def build(id, *entries)
    data = { 'threadId' => 'order', 'runId' => id, 'messages' => [], 'resume' => entries }
    RubyLLM::AgUI::Run.new(chat: chat, input: RubyLLM::AgUI::Input.parse(data), scope: 'alice',
                           store: store, emit_tool_questions: true)
  end

  def stream(run)
    output = StringIO.new
    record = run.stream(to: output)
    decode_sse(output).each { |event| expect_valid_event(event) }
    record
  end

  def answer(id, value)
    { 'interruptId' => id, 'status' => 'resolved', 'payload' => value }
  end

  def draft
    choose = stream(build('start')).pending_interrupts.first
    form = stream(build('choose', answer(choose.id, 'cup'))).pending_interrupts.first
    details = { 'quantity' => 2, 'destination' => 'desk' }
    stream(build('details', answer(form.id, details))).pending_interrupts.first
  end

  it 'accepts one competing answer, replays its form and applies only the separately approved draft once' do
    choice = stream(build('start')).pending_interrupts.first
    attempts = %w[cup plate].to_h { |item| [item, build(item, answer(choice.id, item)).prepare] }
    threads = attempts.transform_values { |run| Thread.new { run.stream(to: StringIO.new) } }
    records = threads.transform_values(&:value)
    expect(records.values.map(&:status)).to contain_exactly(:interrupted, :failed)
    winner, record = records.find { |_, result| result.interrupted? }
    form = record.pending_interrupts.first
    expect(stream(build(winner, answer(choice.id, winner))).pending_interrupts.first.id).to eq(form.id)
    expect { build('late', answer(choice.id, 'cup')).prepare }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    details = { 'quantity' => 2, 'destination' => 'desk' }
    approval = stream(build('details', answer(form.id, details))).pending_interrupts.first
    expect(approval.reason).to eq('tool_call_confirmation')
    expect(chat.draft).to eq(details.merge('item' => winner))
    expect(chat.effects).to eq(0)
    approve = { 'interruptId' => approval.id, 'status' => 'resolved' }
    2.times { expect(stream(build('approve', approve))).to be_succeeded }
    expect(chat.effects).to eq(1)
  end

  it 'leaves the order untouched when denied' do
    approval = draft
    stream(build('deny', { 'interruptId' => approval.id, 'status' => 'cancelled' }))
    expect(chat.effects).to eq(0)
  end

  it 'checks cancellation before applying the change' do
    approval = draft
    chat.acquire('approve')
    chat.cancel_run('approve')
    expect(stream(build('approve', { 'interruptId' => approval.id, 'status' => 'resolved' }))).to be_cancelled
    chat.release
    chat.acquire('another')
    stream(build('another'))
    expect(chat.effects).to eq(0)
  ensure
    chat.release
  end
end

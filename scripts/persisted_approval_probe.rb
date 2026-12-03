# frozen_string_literal: true

require 'webmock'
require_relative '../spec/support/live_harness'

# Run in the disposable generated Rails host. A nil marker is the exact
# representation of an undecided approval persisted by RubyLLM 2.1.
module PersistedApprovalProbe
  module_function

  def verify(first_chat, second_chat)
    return unless first_chat.respond_to?(:pending_questions)

    run(first_chat, 'resolved')
    run(second_chat, 'cancelled')
    puts 'RAILS_PERSISTED_APPROVAL_PASS: unmarked 2.1 rows, approval and denial after reload'
  end

  def run(chat, decision)
    WebMock.enable!
    WebMock.disable_net_connect!
    tool = LiveHarness::FixtureLookup.new
    configure(chat, tool)
    row, interrupt = seed(chat, tool)
    chat = configure(Chat.find(chat.id), tool)
    abort 'expected an unmarked approval' unless chat.pending_questions.empty?
    check_stale_arguments(chat, row, interrupt)
    check_resume(chat, interrupt, tool, decision)
  end

  def seed(chat, tool)
    call = RubyLLM::ToolCall.new(id: "old-#{chat.id}", name: tool.name, arguments: { 'value' => 'fixture' })
    chat.add_message(role: :assistant, content: '', tool_calls: { call.id => call })
    source, = stream(chat, 'original')
    abort "expected an interrupt: #{source.failure}" unless source.interrupted?

    row = RubyLLM::ActiveRecord::ToolCall.find_by!(tool_call_id: call.id)
    row.update!(approval: nil)
    [row, source.interrupts.fetch(0)]
  end

  def configure(chat, tool)
    chat.with_context(RubyLLM::Context.new(LiveHarness.offline_configuration))
    chat.with_model('openai/gpt-4.1-mini', provider: :openrouter, assume_model_exists: true)
    chat.with_tools(tool)
  end

  def stream(chat, id, answers = [])
    input = RubyLLM::AgUI::Input.parse({ 'threadId' => chat.ag_ui_thread_id, 'runId' => id,
                                         'messages' => [], 'resume' => answers })
    output = StringIO.new
    record = RubyLLM::AgUI::Run.new(chat: chat, scope: "actor:#{chat.actor_id}", input: input).stream(to: output)
    [record, output.string.lines.grep(/^data: /).map { |line| JSON.parse(line.delete_prefix('data: ')) }]
  end

  def check_stale_arguments(chat, row, interrupt)
    original = row.arguments
    row.update!(arguments: { 'value' => 'edited' })
    stream(chat, 'stale', [{ 'interruptId' => interrupt.id, 'status' => 'resolved' }])
    abort 'accepted stale arguments'
  rescue RubyLLM::AgUI::ResumeRejectedError
    row.update!(arguments: original)
  end

  def stub_completion
    data = { choices: [{ index: 0, delta: { content: 'done' }, finish_reason: 'stop' }] }
    body = "data: #{JSON.generate(data)}\n\ndata: [DONE]\n\n"
    WebMock.stub_request(:post, 'https://openrouter.ai/api/v1/chat/completions')
           .to_return(headers: { 'Content-Type' => 'text/event-stream' }, body: body)
  end

  def check_resume(chat, interrupt, tool, decision)
    stub_completion
    answer = [{ 'interruptId' => interrupt.id, 'status' => decision }]
    record, events = stream(chat, 'reply', answer)
    abort "failed to resume: #{record.failure}" unless record.succeeded?
    check_call(events, interrupt)
    abort 'reconnect failed' unless stream(chat, 'reply', answer).first.succeeded?
    abort 'wrong execution count' unless tool.calls == (decision == 'resolved' ? 1 : 0)
  end

  def check_call(events, interrupt)
    abort 'repeated call' if events.any? { |event| event['type'] == 'TOOL_CALL_START' }
    results = events.filter_map { |event| event['toolCallId'] if event['type'] == 'TOOL_CALL_RESULT' }
    abort 'wrong call result' unless results == [interrupt.tool_call_id]
  end
end

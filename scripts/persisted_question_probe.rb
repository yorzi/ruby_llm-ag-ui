# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require_relative 'persisted_approval_probe'

# Run only in the generated host. The two responders boot independently and
# must both finish preflight before either may stream its reply.
module PersistedQuestionProbe
  class Draft < RubyLLM::Tool
    attr_reader :result

    def execute
      item = ask('Item?', choices: %w[cup plate])
      details = ask('Details?') do
        integer :quantity
        string :ship_to
      end
      @result = [item, details]
    end
  end

  module_function

  def verify(chat, directory)
    first = seed(chat)
    winner = race(chat.id, directory)
    check_winner(chat, first, winner)
    puts 'RAILS_QUESTIONS_PASS: two workers, one answer, replay, form after reload'
  end

  # RubyLLM's own question form can answer the same persisted call.
  def verify_settled_elsewhere(chat)
    seed(chat)
    Chat.find(chat.id).answer(chat.pending_questions.first.id, 'plate')
    record = run(chat, 'next').stream(to: StringIO.new)
    abort "form missing: #{record.failure}" unless record.awaiting_approval?

    puts 'RAILS_QUESTIONS_PASS: an answer outside AG-UI leaves the thread usable'
  end

  def seed(chat)
    tool = Draft.new
    PersistedApprovalProbe.configure(chat, tool)
    call = RubyLLM::ToolCall.new(id: 'draft', name: tool.name, arguments: {})
    chat.add_message(role: :assistant, content: '', tool_calls: { call.id => call })
    first = run(chat, 'first').stream(to: StringIO.new)
    abort "choice missing: #{first.failure}" unless first.pending_interrupts.first&.question?

    first
  end

  def race(id, directory)
    threads = %w[cup plate].map { |item| Thread.new { child(directory, id, item) } }
    results = threads.to_h(&:value)
    abort "unexpected race: #{results}" unless results.values.sort == %w[failed interrupted]

    results.key('interrupted')
  ensure
    threads&.each(&:join)
  end

  def child(directory, id, item)
    env = { 'DATABASE_URL' => "#{ENV.fetch('DATABASE_URL')}?timeout=5000" }
    output, errors, status = Open3.capture3(env, RbConfig.ruby, File.join(__dir__, 'packaged_host_probe.rb'),
                                            'answer-question', directory, id.to_s, item)
    raise output + errors unless status.success?

    [item, output.lines.last.strip]
  end

  def worker(directory, id, item)
    chat = restore(directory, id)
    question = current(chat)
    abort 'choice lost' unless question.dig('responseSchema', 'enum') == %w[cup plate]

    prepared = run(chat, item, question.fetch('id'), item).prepare
    barrier(directory, item)
    puts prepared.stream(to: StringIO.new).status
  end

  def restore(directory, id)
    WebMock.enable!
    WebMock.disable_net_connect!
    load_models(directory)
    chat = Chat.find(id)
    chat.with_context(RubyLLM::Context.new(LiveHarness.offline_configuration))
    chat.with_tools(Draft.new)
    chat
  end

  def load_models(directory)
    Object.const_set(:ApplicationRecord, Class.new(ActiveRecord::Base) { self.abstract_class = true })
    load File.join(directory, 'app/models/message.rb')
    %w[actor chat].each { |model| load File.join(AgUiDemo::ROOT, "examples/rails_8/app/models/#{model}.rb") }
  end

  def barrier(directory, item)
    File.write(File.join(directory, "ready-#{item}"), '')
    500.times do
      return if Dir[File.join(directory, 'ready-*')].size == 2

      sleep 0.02
    end
    raise 'other responder never reached preflight'
  end

  def current(chat)
    store = RubyLLM::AgUI.config.run_store!
    source = store.latest_interrupted(scope: "actor:#{chat.actor_id}", thread_id: chat.ag_ui_thread_id)
    source.pending_interrupts.fetch(0).to_protocol.as_json
  end

  def run(chat, id, interrupt_id = nil, value = nil)
    data = { 'threadId' => chat.ag_ui_thread_id, 'runId' => id, 'messages' => [] }
    data['resume'] = [{ 'interruptId' => interrupt_id, 'status' => 'resolved', 'payload' => value }] if interrupt_id
    RubyLLM::AgUI::Run.new(chat: chat, scope: "actor:#{chat.actor_id}", emit_tool_questions: true,
                           input: RubyLLM::AgUI::Input.parse(data))
  end

  def check_winner(chat, first, winner)
    tool = Draft.new
    restored = PersistedApprovalProbe.configure(Chat.find(chat.id), tool)
    form = current(restored)
    retry_run = run(restored, winner, first.pending_interrupts.first.id, winner)
    verify_replay(retry_run, form)
    finish(restored, form, winner, tool)
  end

  def verify_replay(retry_run, form)
    replay = retry_run.stream(to: StringIO.new)
    abort 'retry changed the question' unless replay.pending_interrupts.first.id == form['id']
    abort 'form lost' unless form.dig('responseSchema', 'properties', 'ship_to', 'type') == 'string'
  end

  def finish(restored, form, winner, tool)
    PersistedApprovalProbe.stub_completion
    reply = run(restored, 'details', form.fetch('id'), { 'quantity' => 2, 'ship_to' => 'desk' })
    finished = reply.stream(to: StringIO.new)
    expected = [winner, { quantity: 2, ship_to: 'desk' }]
    abort "form failed: #{finished.failure}" unless finished.succeeded? && tool.result == expected
  end
end

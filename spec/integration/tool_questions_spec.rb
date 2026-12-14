# frozen_string_literal: true

RSpec.describe 'RubyLLM tool questions', if: RubyLLM::Chat.method_defined?(:pending_questions) do
  let(:store) { RubyLLM::AgUI::Store::MemoryStore.new }
  let(:answers) { [] }
  let(:chat) do
    configuration = RubyLLM::Configuration.new
    configuration.openai_api_key = 'offline-fixture'
    instance = RubyLLM::Context.new(configuration).chat(model: 'fixture', provider: :openai, assume_model_exists: true)
    # Stop at the tool boundary, before the next provider request.
    def instance.complete = run_tools
    instance
  end

  def ask_with(&block)
    tool = Class.new(RubyLLM::Tool) do
      def self.name = 'ChooseItem'

      define_method(:execute, &block)
    end.new
    chat.with_tools(tool)
    call = RubyLLM::ToolCall.new(id: 'choice', name: tool.name, arguments: {})
    chat.add_message(role: :assistant, content: '', tool_calls: { call.id => call })
  end

  def choose
    results = answers
    ask_with do
      item = ask('Which item?', choices: %w[cup plate])
      results << item
      'done'
    end
  end

  def turn(id, *entries, **options)
    data = { 'threadId' => 't', 'runId' => id, 'messages' => [] }
    data['resume'] = entries unless entries.empty?
    input = RubyLLM::AgUI::Input.parse(data)
    output = StringIO.new
    run = RubyLLM::AgUI::Run.new(chat: chat, input: input, store: store, scope: 'actor', emit_tool_questions: true,
                                 **options)
    run.stream(to: output)
    decode_sse(output).last
  end

  def reply(id, value)
    { 'interruptId' => id, 'status' => 'resolved', 'payload' => value }
  end

  def source
    store.find(scope: 'actor', thread_id: 't', run_id: 'ask')
  end

  it 'projects a choice and accepts an answer once without approving the call' do
    choose
    event = turn('ask')
    expect_valid_event(event)
    question = event.fetch('outcome').fetch('interrupts').first
    expect(question).to include('message' => 'Which item?', 'toolCallId' => 'choice', 'reason' => 'input_required',
                                'responseSchema' => { 'type' => 'string', 'enum' => %w[cup plate] })
    expect(turn('ask')).to eq(event)
    expect(answers).to be_empty
    entry = reply(question.fetch('id'), 'plate')
    expect(turn('answer', entry).dig('outcome', 'type')).to eq('success')
    expect(turn('answer', entry).dig('outcome', 'type')).to eq('success')
    expect(answers).to eq(['plate'])
    expect(source.interrupts.first.status).to eq(:answered)
    expect(source.interrupts.first).not_to be_approved
    expect { turn('late', entry) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
  end

  it 'refuses invalid answers and scope changes before reserving the reply' do
    choose
    id = turn('ask').dig('outcome', 'interrupts', 0, 'id')
    ['lamp', true, { 'answer' => 'plate' }].each do |bad|
      expect { turn('reply', reply(id, bad)) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    end
    expect { turn('reply', reply(id, 'cup'), scope: 'other') }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    expect { turn('reply', reply(id, 'cup'), emit_tool_questions: false) }
      .to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    expect(source.pending_interrupts.map(&:id)).to eq([id])
    expect(answers).to be_empty
    turn('reply', reply(id, 'cup'))
    expect(answers).to eq(['cup'])
  end

  it 'declines a question without approving it or passing a supplied answer' do
    choose
    id = turn('ask').dig('outcome', 'interrupts', 0, 'id')
    turn('reply', { 'interruptId' => id, 'status' => 'cancelled' })
    expect(answers).to eq([nil])
    expect(source.interrupts.first).to be_cancelled
  end

  it 'keeps URL prompts out of the stream' do
    ask_with { ask('Visit', url: 'https://example.org') }
    expect(turn('ask')).to include('code' => 'unsupported_run_state')
  end
end

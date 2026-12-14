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

  def two_steps
    results = answers
    ask_with do
      item = ask('Item?', choices: %w[cup plate])
      details = ask('How many and where?') do
        integer :quantity
        string :ship_to
        boolean :gift_wrap
      end
      results << [item, details]
      'done'
    end
  end

  it 'validates the next form on the same call with exact keys and JSON types' do
    two_steps
    first = turn('ask').dig('outcome', 'interrupts', 0)
    choice = reply(first.fetch('id'), 'plate')
    second = turn('next', choice).fetch('outcome').fetch('interrupts').first
    expect(second['id']).not_to eq(first.fetch('id'))
    expect(second['toolCallId']).to eq(first.fetch('toolCallId'))
    schema = second.fetch('responseSchema')
    expect(schema['properties'].keys).to contain_exactly('quantity', 'ship_to', 'gift_wrap')
    value = { 'quantity' => 2, 'ship_to' => 'desk', 'gift_wrap' => false }
    expect(JSONSchemer.schema(schema).valid?(value)).to be(true)
    expect { turn('reply', choice) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    [value.except('ship_to'), value.merge('gift_wrap' => 0), value.merge('quantity' => '2'),
     value.merge('extra' => true), value.merge('ship_to' => ' ')].each do |bad|
      expect { turn('reply', reply(second['id'], bad)) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    end
    expect(answers).to be_empty
    turn('reply', reply(second['id'], value).merge('metadata' => { 'quantity' => 99 }))
    expect(answers).to eq([['plate', { quantity: 2, ship_to: 'desk', gift_wrap: false }]])
  end

  def ask_twice
    results = answers
    ask_with do |tool_call:|
      item = ask("Item for #{tool_call.id}?", choices: %w[cup plate])
      results << [tool_call.id, item]
      'done'
    end
    calls = chat.messages.last.tool_calls
    calls['another'] = RubyLLM::ToolCall.new(id: 'another', name: calls['choice'].name, arguments: {})
  end

  it 'routes simultaneous replies by id in either order and validates all before applying any' do
    ask_twice
    prompts = turn('ask').fetch('outcome').fetch('interrupts')
    expect(prompts.size).to eq(2)
    one, two = prompts.map { |prompt| prompt['id'] }
    expect { turn('reply', reply(two, 'cup'), reply(one, 'x')) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    expect(source.pending_interrupts.size).to eq(2)
    turn('reply', reply(two, 'cup'), reply(one, 'plate'))
    expect(answers).to contain_exactly([prompts[1]['toolCallId'], 'cup'], [prompts[0]['toolCallId'], 'plate'])
  end

  it 'permits only abandonment at the expiry boundary' do
    choose
    now = Time.utc(2026, 12, 14)
    clock = -> { now }
    id = turn('ask', expires_in: 1, clock: clock).dig('outcome', 'interrupts', 0, 'id')
    now += 1
    expect { turn('reply', reply(id, 'cup'), clock: clock) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    decline = { 'interruptId' => id, 'status' => 'cancelled' }
    expect { turn('reply', decline.merge('payload' => 'plate'), clock: clock) }
      .to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    turn('reply', decline, clock: clock)
    expect(answers).to eq([nil])
    expect(source.interrupts.first).to be_cancelled
  end

  it 'leaves stores without question redemption on the original contract' do
    legacy = Class.new(RubyLLM::AgUI::Store::MemoryStore) { undef_method :redeem_questions }.new
    choose
    expect(turn('ask', store: legacy)).to include('code' => 'unsupported_run_state')
    expect(answers).to be_empty
  end

  it 'does not issue a new id or extend expiry when a client skips the pending question' do
    choose
    original = turn('ask', expires_in: 0)
    expect { turn('different') }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    expect(turn('ask')).to eq(original)
    expect(store.latest_run(scope: 'actor', thread_id: 't').run_id).to eq('ask')
  end

  it 'starts a new turn once the host has settled the question outside AG-UI' do
    choose
    id = turn('ask').dig('outcome', 'interrupts', 0, 'id')
    chat.answer(chat.pending_questions.first, 'plate')
    expect { turn('late', reply(id, 'cup')) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    expect(turn('next').dig('outcome', 'type')).to eq('success')
    expect(answers).to eq(['plate'])
  end

  it 'abandons a prompt settled elsewhere and still answers the question that waits' do
    ask_twice
    settled, waiting = turn('ask').dig('outcome', 'interrupts').map { |prompt| prompt['id'] }
    chat.answer(chat.pending_questions.first, 'plate')
    expect { turn('next') }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    expect { turn('reply', reply(settled, 'cup'), reply(waiting, 'cup')) }
      .to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    event = turn('reply', { 'interruptId' => settled, 'status' => 'cancelled' }, reply(waiting, 'cup'))
    expect(event.dig('outcome', 'type')).to eq('success')
    expect(answers).to contain_exactly(%w[choice plate], %w[another cup])
  end

  it 'abandons a prompt whose call left the chat without declining anything' do
    choose
    id = turn('ask').dig('outcome', 'interrupts', 0, 'id')
    chat.messages.clear
    event = turn('reply', { 'interruptId' => id, 'status' => 'cancelled' })
    expect(event.dig('outcome', 'type')).to eq('success')
    expect(source.interrupts.first).to be_cancelled
    expect(answers).to be_empty
  end

  # Tool#ask takes a Hash of choices from 2.2.3.
  labels = Gem::Version.new(RubyLLM::VERSION) >= Gem::Version.new('2.2.3')
  it 'publishes the labels a person needs to choose and keeps the values as the answer', if: labels do
    results = answers
    ask_with { results << ask('Which card?', choices: { '17' => 'River bank', '42' => 'Money bank' }) }
    prompt = turn('ask').dig('outcome', 'interrupts', 0)
    expect(prompt['responseSchema']).to eq(
      'type' => 'string', 'enum' => %w[17 42],
      'oneOf' => [{ 'const' => '17', 'title' => 'River bank' }, { 'const' => '42', 'title' => 'Money bank' }]
    )
    expect(JSONSchemer.schema(prompt['responseSchema']).valid?('42')).to be(true)
    expect { turn('reply', reply(prompt['id'], 'Money bank')) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    turn('reply', reply(prompt['id'], '42'))
    expect(answers).to eq(['42'])
  end

  it 'publishes field descriptions' do
    ask_with do
      ask('Who is flying?') do
        string :name, description: 'As on the passport'
        integer :age, required: false
      end
    end
    schema = turn('ask').dig('outcome', 'interrupts', 0, 'responseSchema')
    expect(schema['properties']).to eq(
      'name' => { 'type' => 'string', 'description' => 'As on the passport' }, 'age' => { 'type' => 'integer' }
    )
  end

  it 'checks the stored question identity and arguments against the reloaded chat' do
    choose
    id = turn('ask').dig('outcome', 'interrupts', 0, 'id')
    question = chat.pending_questions.first
    allow(chat).to receive(:pending_questions).and_return([question])
    allow(question).to receive(:id).and_return('different')
    expect { turn('reply', reply(id, 'cup')) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    allow(question).to receive(:id).and_call_original
    allow(question.tool_call).to receive(:arguments).and_return('order' => 43)
    expect { turn('reply', reply(id, 'cup')) }.to raise_error(RubyLLM::AgUI::ResumeRejectedError)
    expect(source.pending_interrupts.first.id).to eq(id)
  end
end

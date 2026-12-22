# frozen_string_literal: true

# A model can fail after its first deltas reached the client. RubyLLM then asks
# the next model for the whole answer, so its text must not extend the message
# the failed model left open.
RSpec.describe 'RubyLLM fallbacks with intercepted HTTP' do
  let(:endpoint) { 'https://openrouter.ai/api/v1/chat/completions' }
  let(:chat) do
    configuration = RubyLLM::Configuration.new
    configuration.openrouter_api_key = 'offline-fixture'
    configuration.max_retries = 0
    RubyLLM::Context.new(configuration).chat(model: 'first-model', provider: :openrouter,
                                             assume_model_exists: true).tap do |instance|
      instance.with_fallbacks(second_model)
      instance.add_message(role: :user, content: 'fixture')
    end
  end
  # A fallback resolves by id, so it has to be a model the registry knows.
  let(:second_model) { RubyLLM.models.all.find { |model| model.provider == 'openrouter' }.id }

  def frame(delta, reason: nil)
    body = { id: 'fixture', model: 'fixture', choices: [{ index: 0, delta: delta, finish_reason: reason }.compact] }
    "data: #{JSON.generate(body)}\n\n"
  end

  def answer(model, body)
    stub_request(:post, endpoint).with(body: hash_including('model' => model))
                                 .to_return(headers: { 'Content-Type' => 'text/event-stream' }, body: body)
  end

  def run
    output = StringIO.new
    input = RubyLLM::AgUI::Input.parse({ 'threadId' => 't', 'runId' => 'r', 'messages' => [] })
    record = RubyLLM::AgUI::Run.new(chat: chat, input: input, scope: 'actor:1',
                                    store: RubyLLM::AgUI::Store::MemoryStore.new).stream(to: output)
    expect(record).to be_succeeded
    decode_sse(output).each { |event| expect_valid_event(event) }
  end

  it 'gives the answer of the fallback its own message' do
    overloaded = { error: { message: 'overloaded', code: 503, type: 'server_error' } }
    answer('first-model', "#{frame({ content: 'Partial' })}data: #{JSON.generate(overloaded)}\n\n")
    answer(second_model, "#{frame({ content: 'Whole answer' })}#{frame({}, reason: 'stop')}data: [DONE]\n\n")

    text = run.select { |event| event['type'] == 'TEXT_MESSAGE_CONTENT' }
              .group_by { |event| event['messageId'] }.values.map { |deltas| deltas.map { |d| d['delta'] }.join }

    expect(chat.messages.last.content).to eq('Whole answer')
    expect(text).to eq(['Partial', 'Whole answer'])
  end

  it 'reports the queued message a person sent mid-turn to nobody as assistant text',
     if: RubyLLM::Chat.method_defined?(:queue) do
    chat.queue('Use the other file')
    answer('first-model', "#{frame({ content: 'Done' })}#{frame({}, reason: 'stop')}data: [DONE]\n\n")

    text = run.filter_map { |event| event['delta'] if event['type'] == 'TEXT_MESSAGE_CONTENT' }

    expect(chat.messages.map(&:content)).to include('Use the other file')
    expect(text.uniq).to eq(['Done'])
  end
end

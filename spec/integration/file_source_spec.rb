# frozen_string_literal: true

RSpec.describe 'Provider file handles' do
  def parse(source)
    parts = %w[image audio video document].map { |type| { 'type' => type, 'source' => source } }
    messages = [{ 'id' => '1', 'role' => 'user', 'content' => [{ 'type' => 'text', 'text' => 'read' }, *parts] }]
    RubyLLM::AgUI::Input.parse({ 'threadId' => 't', 'runId' => 'r', 'messages' => messages })
  end

  it 'preserves file sources as opaque handles in typed media and SSE' do
    source = { 'type' => 'file', 'value' => 'files/abc', 'provider' => 'example', 'mimeType' => 'application/pdf' }
    input = parse(source)
    message = input.messages.first
    expect(message).to be_a(AgUiProtocol::Core::Types::UserMessage)
    expect(message.content.first.text).to eq('read')
    expect(message.content.drop(1).map(&:type)).to eq(%w[image audio video document])
    message.content.drop(1).each do |part|
      expect(part.source).to have_attributes(type: 'file', value: 'files/abc', provider: 'example',
                                             mime_type: 'application/pdf')
      expect(part.source.value).to be_frozen
      expect(part.source.as_json).to eq(source)
    end
    output = StringIO.new
    chat = FakeChat.new { |fake| fake.reply(content: 'OK') }
    RubyLLM::AgUI::Run.new(input: input, scope: 'test', chat: chat,
                           store: RubyLLM::AgUI::Store::MemoryStore.new).stream(to: output)
    start = decode_sse(output).first
    expect_valid_event(start)
    expect(start.dig('input', 'messages', 0, 'content', 1, 'source')).to eq(source)
  end

  it 'accepts a bare handle and requires a string value, provider and MIME type when present' do
    source = { 'type' => 'file', 'value' => 'opaque' }
    expect(parse(source).messages.first.content.last.source.value).to eq('opaque')
    [source.except('value'), source.merge('provider' => 7), source.merge('mimeType' => [])].each do |invalid|
      expect { parse(invalid) }.to raise_error(RubyLLM::AgUI::InvalidInputError)
    end
  end
end

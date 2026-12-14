# frozen_string_literal: true

RSpec.describe 'Application data on the wire' do
  let(:payload) { { 'item_id' => 'cup', 'next_step' => nil, 'options' => [nil, false, { 'a_b' => nil }] } }
  let(:tool) { { 'name' => 'pick', 'description' => 'Choose', 'parameters' => { 'properties' => payload } } }
  let(:input) do
    RubyLLM::AgUI::Input.parse({ 'threadId' => 't', 'runId' => 'r', 'messages' => [], 'tools' => [tool],
                                 'state' => payload, 'forwardedProps' => payload })
  end
  let(:store) { RubyLLM::AgUI::Store::MemoryStore.new }

  def events(chat, **options)
    output = StringIO.new
    RubyLLM::AgUI::Run.new(input: input, scope: 'test', chat: chat, store: store, **options).stream(to: output)
    decode_sse(output)
  end

  it 'echoes the accepted input unchanged on start and reconnect' do
    chat = FakeChat.new { |fake| fake.reply(content: 'OK') }
    expect(events(chat).first.fetch('input')).to eq(input.to_h)
    replay = events(chat)
    expect(replay.first.fetch('input')).to eq(input.to_h)
    expect(replay[1].fetch('snapshot')).to eq(payload)
  end

  it 'preserves keys, nulls and booleans from the progress redactor' do
    chat = FakeChat.new do |fake|
      fake.call_tool(id: 'c', name: 'pick', arguments: {})
      fake.progress(RubyLLM::ToolCall.new(id: 'c', name: 'pick', arguments: {}), value: 1)
      fake.tool_result(content: 'ok', tool_call_id: 'c')
    end
    policy = ->(kind, value) { kind == :tool_progress ? payload : value }
    frames = events(chat, emit_tool_progress: true, redact: policy)
    activity = frames.find { |frame| frame['type'] == 'ACTIVITY_SNAPSHOT' }
    expect(activity.fetch('content')).to eq('toolCallId' => 'c', 'progress' => payload)
  end
end

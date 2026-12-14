# frozen_string_literal: true

RSpec.describe 'Run input on the wire' do
  let(:base) { { 'threadId' => 't', 'runId' => 'r', 'messages' => [] } }
  let(:opaque) { { 'extra' => { 'key' => true } } }
  let(:tool) { { 'name' => 'pick', 'description' => 'Choose', 'parameters' => opaque, 'metadata' => opaque } }
  let(:call) { { 'id' => 'c', 'type' => 'function', 'function' => { 'name' => 'pick', 'arguments' => '{}' } } }

  def parse(fields, **options)
    RubyLLM::AgUI::Input.parse(base.merge(fields), **options)
  end

  it 'requires a tool description and well-formed known fields' do
    [
      { 'tools' => [tool.except('description')] }, { 'tools' => [tool.merge('parameters' => nil)] },
      { 'tools' => [tool.merge('metadata' => false)] }, { 'resume' => [resume.merge('payload' => nil)] },
      { 'messages' => [assistant(call.except('type'))] }, { 'messages' => [assistant(call.merge('type' => 'x'))] },
      { 'messages' => [assistant(call).merge('content' => nil)] }, { 'context' => nil }
    ].each do |fields|
      expect { parse(fields) }.to raise_error(RubyLLM::AgUI::InvalidInputError)
    end
  end

  def assistant(value)
    { 'role' => 'assistant', 'id' => 'm', 'toolCalls' => [value] }
  end

  def resume
    { 'interruptId' => 'i', 'status' => 'resolved', 'payload' => opaque, 'metadata' => opaque }
  end

  it 'strips additions to closed objects before hashing, with warnings and strict rejection' do
    fields = { 'messages' => [assistant(call)], 'tools' => [tool], 'resume' => [resume],
               'context' => [{ 'description' => 'd', 'value' => 'v' }] }
    clean = parse(fields)
    [*fields.values.flatten, call, call.fetch('function')].each { |part| part['extra'] = 1 }
    stripped = parse(fields)
    expect(stripped.to_h).to eq(clean.to_h)
    expect(stripped.digest).to eq(clean.digest)
    expect(stripped.warnings.size).to eq(6)
    expect(stripped.tools.first.fetch('metadata')).to eq(opaque)
    expect { parse(fields, strict: true) }.to raise_error(RubyLLM::AgUI::InvalidInputError)
  end

  it 'keeps reply metadata separate from the typed answer' do
    reply = resume.merge('payload' => false)
    entry = parse({ 'resume' => [reply] }).resume.first
    expect(entry.metadata).to eq(opaque)
    expect(entry.metadata.fetch('extra')).to be_frozen
    expect(entry.payload).to be(false)
    expect(entry.to_h).to eq(reply)
    bare = reply.except('metadata')
    expect(parse({ 'resume' => [bare] }).resume.first.to_h).to eq(bare)
  end

  def user(parts)
    { 'messages' => [{ 'role' => 'user', 'id' => 'm', 'content' => parts }] }
  end

  it 'strips unknown parts and source kinds, while preserving open part metadata' do
    image = { 'type' => 'image', 'metadata' => opaque, 'source' => { 'type' => 'url', 'value' => 'local' } }
    extra = image.merge('source' => image['source'].merge('extra' => true), 'extra' => 1)
    fields = user([extra, { 'type' => 'future' }, image.merge('source' => { 'type' => 'future' })])
    input = parse(fields)
    expect(input.to_h.dig('messages', 0, 'content')).to eq([image])
    expect(input.messages.first.content.size).to eq(1)
    expect(input.warnings.size).to eq(4)
    expect { parse(fields, strict: true) }.to raise_error(RubyLLM::AgUI::InvalidInputError)
  end

  it 'refuses malformed known parts in both user messages and tool results' do
    [{}, { 'type' => 'text' }, { 'type' => 'image', 'source' => { 'type' => 'data', 'value' => 'x' } },
     { 'type' => 'binary', 'mimeType' => 'image/png', 'id' => 'x' }].each do |part|
      expect { parse(user([part])) }.to raise_error(RubyLLM::AgUI::InvalidInputError)
      fields = { 'messages' => [{ 'role' => 'tool', 'id' => 'm', 'toolCallId' => 'c', 'content' => [part] }] }
      expect { parse(fields) }.to raise_error(RubyLLM::AgUI::InvalidInputError)
    end
  end

  it 'converts legacy data and URL parts before the typed model and wire echo' do
    parts = [{ 'type' => 'binary', 'mimeType' => 'image/png', 'data' => 'aGk=', 'filename' => 'a.png' },
             { 'type' => 'binary', 'mime_type' => 'application/pdf', 'url' => 'local', 'fileName' => 'x.pdf' }]
    input = parse(user(parts))
    expect(input.messages.first.content.map(&:type)).to eq(%w[image document])
    expect(input.to_h.dig('messages', 0, 'content', 0, 'metadata')).to eq('filename' => 'a.png')
    expect(input.to_h.dig('messages', 0, 'content', 1, 'source', 'type')).to eq('url')
    expect(input.to_h.dig('messages', 0, 'content', 1, 'metadata')).to eq('filename' => 'x.pdf')
    expect(input.warnings.size).to eq(2)
  end
end

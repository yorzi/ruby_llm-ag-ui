# frozen_string_literal: true

RSpec.describe 'Boolean application data' do
  let(:base) { { 'threadId' => 't', 'runId' => 'r', 'messages' => [] } }
  let(:store) { RubyLLM::AgUI::Store::MemoryStore.new }

  def stream(input)
    output = StringIO.new
    chat = FakeChat.new { |fake| fake.reply(content: 'OK') }
    RubyLLM::AgUI::Run.new(input: input, chat: chat, scope: 'test', store: store).stream(to: output)
    decode_sse(output)
  end

  %w[state forwardedProps].each do |key|
    it "distinguishes #{key} false from the default on new runs and retries" do
      input = RubyLLM::AgUI::Input.parse(base.merge(key => false))
      omitted = RubyLLM::AgUI::Input.parse(base)
      expect(input.to_h.fetch(key)).to be(false)
      expect(input.digest).not_to eq(omitted.digest)
      expect(stream(input).first.fetch('input').fetch(key)).to be(false)
      expect(stream(input)[1].fetch('snapshot')).to eq(input.state)
      expect { stream(omitted) }.to raise_error(RubyLLM::AgUI::RunConflictError)
    end
  end
end

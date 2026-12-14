# frozen_string_literal: true

RSpec.describe 'Protocol negotiation' do
  let(:base) { { 'threadId' => 't', 'runId' => 'r', 'messages' => [] } }

  %w[1.1 1.10 future].each do |version|
    it "warns once and serves #{version} as 1.0, including reconnect" do
      logger = instance_spy(Logger)
      input = RubyLLM::AgUI::Input.parse(base.merge('protocolVersion' => version), logger: logger, strict: true)
      expect(input.warnings.size).to eq(1)
      expect(logger).to have_received(:warn).with(/protocolVersion/).once
      store = RubyLLM::AgUI::Store::MemoryStore.new
      chat = FakeChat.new { |fake| fake.reply(content: 'OK') }
      2.times do
        output = StringIO.new
        RubyLLM::AgUI::Run.new(input: input, store: store, scope: 'test', chat: chat).stream(to: output)
        start = decode_sse(output).first
        expect(start.fetch('protocolVersion')).to eq('1.0')
        expect(start.dig('input', 'protocolVersion')).to eq(version)
        expect_valid_event(start)
      end
    end
  end

  it 'accepts an absent or current version without warnings' do
    expect(RubyLLM::AgUI::Input.parse(base).warnings).to be_empty
    expect(RubyLLM::AgUI::Input.parse(base.merge('protocolVersion' => '1.0')).warnings).to be_empty
  end

  it 'refuses malformed field types and unsupported major versions' do
    [nil, 1, false, {}].each do |value|
      expect { RubyLLM::AgUI::Input.parse(base.merge('protocolVersion' => value)) }
        .to raise_error(RubyLLM::AgUI::InvalidInputError)
    end
    expect { RubyLLM::AgUI::Input.parse(base.merge('protocolVersion' => '2.0')) }
      .to raise_error(RubyLLM::AgUI::UnsupportedProtocolVersionError)
  end
end

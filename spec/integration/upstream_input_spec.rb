# frozen_string_literal: true

RSpec.describe 'AG-UI 1.0 input fixtures' do
  cases = JSON.parse(File.read(File.expand_path('../fixtures/schema/input-cases.json', __dir__)))
  let(:translated) do
    %w[
      UserMessage/invalid/legacy-binary-part
      UserMessage/invalid/part-shaped-like-media-with-unknown-type
      ToolMessage/invalid/content-part-unknown-type
    ]
  end
  let(:request_schema) do
    JSONSchemer.schema(JSON.parse(File.read(SchemaHelper::SCHEMA_PATH)).merge('$ref' => '#/$defs/RunAgentInput'))
  end

  def request(group, value)
    return value if group == 'RunAgentInput'

    key = { 'Tool' => 'tools', 'ResumeEntry' => 'resume' }.fetch(group, 'messages')
    { 'threadId' => 't', 'runId' => 'r', 'messages' => [] }.merge(key => [value])
  end

  # A resume fixture has no associated chat. Check the actual encoder without
  # inventing a stored approval that would give that request meaning.
  def start_event(input)
    output = StringIO.new
    event = RubyLLM::AgUI::Protocol.run_started(thread_id: input.thread_id, run_id: input.run_id, input: input.to_h)
    RubyLLM::AgUI::SSEWriter.new(output).write(event)
    decode_sse(output).fetch(0)
  end

  cases.each do |path, value|
    it path do
      group, label = path.split('/')
      body = request(group, value)
      expect(request_schema.valid?(body)).to eq(label == 'valid')
      if label == 'invalid' && !translated.include?(path)
        expect { RubyLLM::AgUI::Input.parse(body) }.to raise_error(RubyLLM::AgUI::InvalidInputError)
      else
        input = RubyLLM::AgUI::Input.parse(body)
        expect(input.warnings.empty?).to eq(label == 'valid')
        event = start_event(input)
        expect_valid_event(event)
        expect(event.fetch('input')).to eq(input.to_h)
      end
    end
  end
end

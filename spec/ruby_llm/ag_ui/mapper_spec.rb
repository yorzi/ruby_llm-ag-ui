# frozen_string_literal: true

RSpec.describe RubyLLM::AgUI::Mapper do
  subject(:mapper) { described_class.new(thread_id: 'thread-1', run_id: 'run-1', redact: redact) }

  let(:redact) { RubyLLM::AgUI::Redaction.method(:none) }

  # The emitted event types, which is what the ordering rules are about.
  def types(events)
    events.map(&:type)
  end

  def schema_valid!(events)
    events.each { |event| expect_valid_event(JSON.parse(event.to_json)) }
  end

  describe 'continued tool calls' do
    it 'keeps the original result but still opens a new provider call' do
      mapper.continue_tool_calls(['original'])
      expect(mapper.before_tool_call(tool_call(id: 'original', name: 'lookup'))).to be_empty
      result = mapper.message(tool_message(content: 'ready', tool_call_id: 'original'))
      expect(types(result)).to include('TOOL_CALL_RESULT')
      expect(types(mapper.before_tool_call(tool_call(id: 'new', name: 'lookup')))).to include('TOOL_CALL_START')
      schema_valid!(result)
    end
  end

  describe 'identity' do
    it 'exposes the run it is projecting' do
      expect(mapper.thread_id).to eq('thread-1')
      expect(mapper.run_id).to eq('run-1')
    end
  end

  describe 'streamed text (FR-03)' do
    it 'opens one message, emits one delta per chunk and closes on the message' do
      events = mapper.chunk(chunk(content: 'Hello '))
      events.concat(mapper.chunk(chunk(content: 'world')))
      events.concat(mapper.message(assistant_message(content: 'Hello world')))

      expect(types(events)).to eq(
        %w[STEP_STARTED TEXT_MESSAGE_START TEXT_MESSAGE_CONTENT TEXT_MESSAGE_CONTENT TEXT_MESSAGE_END STEP_FINISHED]
      )
      starts = events.select { |e| e.type == 'TEXT_MESSAGE_START' }
      expect(starts.length).to eq(1)
      expect(starts.first.role).to eq('assistant')
      expect(events.select { |e| e.type == 'TEXT_MESSAGE_CONTENT' }.map(&:delta)).to eq(['Hello ', 'world'])
      expect(events.select { |e| e.type == 'TEXT_MESSAGE_END' }.map(&:message_id)).to eq([starts.first.message_id])
      schema_valid!(events)
    end

    it 'ignores a chunk with no content' do
      expect(mapper.chunk(chunk)).to eq([])
      expect(mapper.chunk(chunk(finish_reason: :stop)).map(&:type)).to eq([])
    end

    it 'scopes the message id to the run, so two runs never collide' do
      other = described_class.new(thread_id: 'thread-1', run_id: 'run-2')
      first = mapper.chunk(chunk(content: 'a')).find { |e| e.type == 'TEXT_MESSAGE_START' }
      second = other.chunk(chunk(content: 'a')).find { |e| e.type == 'TEXT_MESSAGE_START' }
      expect(first.message_id).to start_with('run-1:')
      expect(second.message_id).to start_with('run-2:')
      expect(first.message_id).not_to eq(second.message_id)
    end
  end

  describe 'a provider that does not stream (FR-03)' do
    it 'emits the text from the final message' do
      events = mapper.message(assistant_message(content: 'No chunks here'))
      expect(types(events)).to eq(%w[STEP_STARTED TEXT_MESSAGE_START TEXT_MESSAGE_CONTENT
                                     TEXT_MESSAGE_END STEP_FINISHED])
      expect(events.find { |e| e.type == 'TEXT_MESSAGE_CONTENT' }.delta).to eq('No chunks here')
      schema_valid!(events)
    end

    it 'does not repeat text the stream already delivered' do
      mapper.chunk(chunk(content: 'streamed'))
      events = mapper.message(assistant_message(content: 'streamed'))
      expect(types(events)).not_to include('TEXT_MESSAGE_START', 'TEXT_MESSAGE_CONTENT')
      expect(types(events)).to eq(%w[TEXT_MESSAGE_END STEP_FINISHED])
    end
  end

  describe 'streamed tool calls (FR-03)' do
    it 'emits start on the naming fragment, one delta per fragment, and end at the completion' do
      named = streamed_tool_calls(id: 'call_1', name: 'search', arguments: '{"q":')
      events = []
      events.concat(mapper.chunk(chunk(tool_calls: named)))
      events.concat(mapper.chunk(chunk(tool_calls: streamed_tool_calls(arguments: '"ruby"}'))))
      events.concat(mapper.chunk(chunk(finish_reason: :tool_calls)))

      expect(types(events)).to eq(%w[STEP_STARTED TOOL_CALL_START TOOL_CALL_ARGS TOOL_CALL_ARGS
                                     TOOL_CALL_END STEP_FINISHED])
      start = events.find { |e| e.type == 'TOOL_CALL_START' }
      expect(start.tool_call_id).to eq('call_1')
      expect(start.tool_call_name).to eq('search')
      expect(events.select { |e| e.type == 'TOOL_CALL_ARGS' }.map(&:delta)).to eq(['{"q":', '"ruby"}'])
      schema_valid!(events)
    end

    it 'does not re-synthesise the arguments from the final message' do
      mapper.chunk(chunk(tool_calls: streamed_tool_calls(id: 'call_1', name: 'search', arguments: '{"q":"ruby"}')))
      events = mapper.message(
        assistant_message(
          tool_calls: { 'call_1' => tool_call(id: 'call_1', name: 'search', arguments: { 'q' => 'ruby' }) }
        )
      )
      expect(types(events)).to eq(%w[TOOL_CALL_END STEP_FINISHED])
    end

    it 'buffers argument fragments that arrive before the call is named' do
      events = mapper.chunk(chunk(tool_calls: streamed_tool_calls(arguments: '{"q":')))
      expect(types(events)).to eq([])

      named = streamed_tool_calls(id: 'call_1', name: 'search', arguments: '"ruby"}')
      events.concat(mapper.chunk(chunk(tool_calls: named)))
      expect(types(events)).to eq(%w[STEP_STARTED TOOL_CALL_START TOOL_CALL_ARGS TOOL_CALL_ARGS])
      expect(events.select { |e| e.type == 'TOOL_CALL_ARGS' }.map(&:delta)).to eq(['{"q":', '"ruby"}'])
      schema_valid!(events)
    end

    it 'skips the empty input object a call opens with before partial JSON' do
      opening = { 0 => tool_call(id: 'toolu_1', name: 'search', arguments: {}) }
      events = mapper.chunk(chunk(tool_calls: opening))
      events.concat(mapper.chunk(chunk(tool_calls: streamed_tool_calls(arguments: '{"q":"ruby"}'))))

      expect(events.select { |e| e.type == 'TOOL_CALL_ARGS' }.map(&:delta)).to eq(['{"q":"ruby"}'])
    end

    it 'sends the complete arguments once when the stream sent no argument bytes' do
      opening = { 0 => tool_call(id: 'toolu_1', name: 'ping', arguments: {}) }
      events = mapper.chunk(chunk(tool_calls: opening))
      events.concat(mapper.message(
                      assistant_message(tool_calls: { 'toolu_1' => tool_call(id: 'toolu_1', name: 'ping') })
                    ))
      events.concat(mapper.before_tool_call(tool_call(id: 'toolu_1', name: 'ping')))

      expect(types(events)).to eq(%w[STEP_STARTED TOOL_CALL_START TOOL_CALL_ARGS TOOL_CALL_END STEP_FINISHED])
      expect(events.find { |e| e.type == 'TOOL_CALL_ARGS' }.delta).to eq('{}')
    end

    it 'serializes arguments a stream delivers as a parsed object' do
      whole = { 'call_1' => tool_call(id: 'call_1', name: 'search', arguments: { 'q' => 'ruby' }) }
      events = mapper.chunk(chunk(tool_calls: whole))

      expect(events.select { |e| e.type == 'TOOL_CALL_ARGS' }.map(&:delta)).to eq(['{"q":"ruby"}'])
      schema_valid!(events)
    end

    it 'closes an open text message before the tool call starts' do
      events = mapper.chunk(chunk(content: 'Let me look'))
      later = streamed_tool_calls(id: 'call_1', name: 'search', arguments: '{}')
      events.concat(mapper.chunk(chunk(tool_calls: later)))
      expect(types(events)).to eq(%w[STEP_STARTED TEXT_MESSAGE_START TEXT_MESSAGE_CONTENT
                                     TEXT_MESSAGE_END TOOL_CALL_START TOOL_CALL_ARGS])
      text_start = events.find { |e| e.type == 'TEXT_MESSAGE_START' }
      tool_start = events.find { |e| e.type == 'TOOL_CALL_START' }
      expect(tool_start.parent_message_id).to eq(text_start.message_id)
      schema_valid!(events)
    end
  end

  describe '#before_tool_call (FR-03)' do
    it 'only closes a call the stream already reported' do
      mapper.chunk(chunk(tool_calls: streamed_tool_calls(id: 'call_1', name: 'search', arguments: '{}')))
      events = mapper.before_tool_call(tool_call(id: 'call_1', name: 'search', arguments: { 'q' => 'ruby' }))
      expect(types(events)).to eq(%w[TOOL_CALL_END])
    end

    it 'opens and closes a call the provider never streamed' do
      events = mapper.before_tool_call(tool_call(id: 'call_1', name: 'search', arguments: { 'q' => 'ruby' }))
      expect(types(events)).to eq(%w[STEP_STARTED TOOL_CALL_START TOOL_CALL_ARGS TOOL_CALL_END])
      expect(events.find { |e| e.type == 'TOOL_CALL_ARGS' }.delta).to eq('{"q":"ruby"}')
      schema_valid!(events)
    end

    it 'does not open the same call twice' do
      first = mapper.before_tool_call(tool_call(id: 'call_1', name: 'search', arguments: { 'q' => 'ruby' }))
      second = mapper.before_tool_call(tool_call(id: 'call_1', name: 'search', arguments: { 'q' => 'ruby' }))
      expect(types(first)).to include('TOOL_CALL_START')
      expect(types(second)).to eq([])
    end
  end

  describe 'tool results (FR-03) and redaction (FR-05)' do
    let(:redact) { nil }

    before { RubyLLM::AgUI.config.redact = RubyLLM::AgUI::Redaction.method(:none) }

    it 'answers the call with the protocol tool result shape' do
      events = mapper.message(tool_message(content: 'order 42 cancelled', tool_call_id: 'call_1'))
      expect(types(events)).to eq(%w[STEP_STARTED TOOL_CALL_RESULT])
      result = events.last
      expect(result.tool_call_id).to eq('call_1')
      expect(result.message_id).to eq('run-1:tool:call_1')
      expect(result.content).to eq('order 42 cancelled')
      expect(result.role).to eq('tool')
      schema_valid!(events)
    end

    it 'holds the tool round open until the next completion closes its step' do
      events = mapper.message(tool_message(content: 'ok', tool_call_id: 'call_1'))
      events.concat(mapper.chunk(chunk(content: 'Done')))
      expect(types(events)).to eq(%w[STEP_STARTED TOOL_CALL_RESULT STEP_FINISHED STEP_STARTED
                                     TEXT_MESSAGE_START TEXT_MESSAGE_CONTENT])
      schema_valid!(events)
    end

    context 'with the default policy' do
      let(:redact) { RubyLLM::AgUI::Redaction.method(:default) }

      it 'keeps the shape and withholds the content' do
        events = mapper.message(tool_message(content: 'sk-live-secret', tool_call_id: 'call_1'))
        expect(events.last.content).to eq(RubyLLM::AgUI::Redaction::PLACEHOLDER)
        expect(JSON.generate(events.last.to_h)).not_to include('sk-live-secret')
      end

      it 'warns once that the host has not chosen a policy' do
        logger = instance_double(Logger, warn: nil)
        warming = described_class.new(thread_id: 't', run_id: 'r', redact: RubyLLM::AgUI::Redaction.method(:default),
                                      logger: logger)
        2.times { warming.message(tool_message(content: 'x', tool_call_id: 'call_1')) }
        expect(logger).to have_received(:warn).once
      end
    end
  end

  describe 'private reasoning stays private (FR-03 negative case)' do
    it 'never emits a reasoning event, even when a chunk carries thinking' do
      thinking = RubyLLM::Thinking.build(text: 'the secret plan')
      events = mapper.chunk(chunk(content: 'ok', thinking: thinking))
      events.concat(mapper.close)
      expect(types(events)).not_to include(a_string_matching(/REASONING|THINKING/))
      expect(JSON.generate(events.map(&:to_h))).not_to include('secret plan')
    end
  end

  describe '#fallback' do
    it 'ends what the failed model streamed, so the next model opens its own message' do
      events = mapper.chunk(chunk(content: 'Hel'))
      events.concat(mapper.fallback)
      events.concat(mapper.chunk(chunk(content: 'Hello')))
      events.concat(mapper.message(assistant_message(content: 'Hello')))

      expect(types(events)).to eq(
        %w[STEP_STARTED TEXT_MESSAGE_START TEXT_MESSAGE_CONTENT TEXT_MESSAGE_END STEP_FINISHED] * 2
      )
      expect(events.select { |e| e.type == 'TEXT_MESSAGE_START' }.map(&:message_id).uniq.length).to eq(2)
      schema_valid!(events)
    end

    it 'reports the answer of a fallback that does not stream' do
      mapper.chunk(chunk(content: 'Hel'))
      mapper.fallback
      events = mapper.message(assistant_message(content: 'Hello'))

      expect(events.filter_map { |e| e.delta if e.type == 'TEXT_MESSAGE_CONTENT' }).to eq(['Hello'])
    end

    it 'keeps an unnamed fragment of the failed model out of the next call' do
      mapper.chunk(chunk(tool_calls: { 0 => tool_call(id: 'c1', name: 'search', arguments: '{"q":') }))
      ended = mapper.fallback
      events = mapper.chunk(chunk(tool_calls: { 0 => tool_call(id: 'c2', name: 'search', arguments: '{"q":"x"}') }))

      expect(ended.filter_map { |e| e.tool_call_id if e.type == 'TOOL_CALL_END' }).to eq(['c1'])
      expect(events.filter_map { |e| [e.tool_call_id, e.delta] if e.type == 'TOOL_CALL_ARGS' })
        .to eq([['c2', '{"q":"x"}']])
    end

    it 'maps nothing when nothing was streamed or the run is over' do
      expect(mapper.fallback).to eq([])
      mapper.chunk(chunk(content: 'Hel'))
      mapper.close
      expect(mapper.fallback).to eq([])
    end
  end

  describe 'a message the assistant did not write' do
    it 'never reports a queued user message as assistant text' do
      expect(mapper.message(RubyLLM::Message.new(role: :user, content: 'Use the other file'))).to eq([])
    end

    it 'keeps a conversation summary private', if: RubyLLM::Message.method_defined?(:compaction?) do
      summary = RubyLLM::Message.new(role: :assistant, content: 'The person asked for a refund.',
                                     raw_content: { RubyLLM::Message::COMPACTION => {} })
      expect(mapper.message(summary)).to eq([])
    end

    it 'keeps the open answer intact' do
      mapper.chunk(chunk(content: 'Hel'))
      mapper.message(RubyLLM::Message.new(role: :system, content: 'internal instructions'))
      expect(types(mapper.chunk(chunk(content: 'lo')))).to eq(%w[TEXT_MESSAGE_CONTENT])
    end
  end

  describe '#close (FR-05)' do
    it 'closes an open text message and its step before the terminal event' do
      mapper.chunk(chunk(content: 'partial'))
      expect(types(mapper.close)).to eq(%w[TEXT_MESSAGE_END STEP_FINISHED])
      schema_valid!(mapper.close)
    end

    it 'closes a streamed tool call the provider never ended' do
      mapper.chunk(chunk(tool_calls: streamed_tool_calls(id: 'call_1', name: 'search', arguments: '{}')))
      expect(types(mapper.close)).to eq(%w[TOOL_CALL_END STEP_FINISHED])
      schema_valid!(mapper.close)
    end

    it 'is idempotent' do
      mapper.chunk(chunk(content: 'partial'))
      mapper.close
      expect(mapper.close).to eq([])
    end

    it 'closes nothing when nothing is open' do
      expect(mapper.close).to eq([])
    end
  end

  describe 'a multi-step turn (FR-03)' do
    it 'emits a schema-valid run for text, a streamed tool call, a result and a second completion' do
      streamed = streamed_tool_calls(id: 'call_1', name: 'search', arguments: '{"q":"ruby"}')
      invoked = tool_call(id: 'call_1', name: 'search', arguments: { 'q' => 'ruby' })

      events = []
      events.concat(mapper.chunk(chunk(content: 'Checking')))
      events.concat(mapper.chunk(chunk(tool_calls: streamed)))
      events.concat(mapper.message(assistant_message(tool_calls: { 'call_1' => invoked })))
      events.concat(mapper.before_tool_call(invoked))
      events.concat(mapper.message(tool_message(content: '3 results', tool_call_id: 'call_1')))
      events.concat(mapper.chunk(chunk(content: 'Found three.')))
      events.concat(mapper.message(assistant_message(content: 'Found three.')))
      events.concat(mapper.close)

      expect(types(events)).to eq(
        %w[
          STEP_STARTED TEXT_MESSAGE_START TEXT_MESSAGE_CONTENT TEXT_MESSAGE_END TOOL_CALL_START TOOL_CALL_ARGS
          TOOL_CALL_END STEP_FINISHED STEP_STARTED TOOL_CALL_RESULT STEP_FINISHED STEP_STARTED TEXT_MESSAGE_START
          TEXT_MESSAGE_CONTENT TEXT_MESSAGE_END STEP_FINISHED
        ]
      )
      schema_valid!(events)
    end

    it 'opens a later round call that reuses the stream index of an earlier one' do
      first = tool_call(id: 'call_1', name: 'search', arguments: { 'q' => 'ruby' })
      second = tool_call(id: 'call_2', name: 'search', arguments: { 'q' => 'rails' })
      mapper.chunk(chunk(tool_calls: streamed_tool_calls(id: 'call_1', name: 'search', arguments: '{"q":"ruby"}')))
      mapper.message(assistant_message(tool_calls: { 'call_1' => first }))
      mapper.before_tool_call(first)
      mapper.message(tool_message(content: 'done', tool_call_id: 'call_1'))

      events = mapper.chunk(chunk(tool_calls: streamed_tool_calls(id: 'call_2', name: 'search', arguments: '')))
      events.concat(mapper.chunk(chunk(tool_calls: streamed_tool_calls(arguments: '{"q":"rails"}'))))
      events.concat(mapper.message(assistant_message(tool_calls: { 'call_2' => second })))
      events.concat(mapper.before_tool_call(second))

      expect(types(events)).to eq(%w[STEP_FINISHED STEP_STARTED TOOL_CALL_START TOOL_CALL_ARGS TOOL_CALL_END
                                     STEP_FINISHED])
      expect(events.filter_map { |e| e.tool_call_id if e.respond_to?(:tool_call_id) }.uniq).to eq(['call_2'])
      schema_valid!(events)
    end

    it 'attaches an unkeyed fragment to the latest streamed call' do
      events = mapper.chunk(chunk(tool_calls: streamed_tool_calls(id: 'call_1', name: 'search', arguments: '{"q":')))
      events.concat(mapper.chunk(chunk(tool_calls: { nil => tool_call(id: nil, name: nil, arguments: '"ruby"}') })))

      expect(events.select { |e| e.type == 'TOOL_CALL_ARGS' }.map { |e| [e.tool_call_id, e.delta] })
        .to eq([%w[call_1 {"q":], %w[call_1 "ruby"}]])
    end
  end

  describe 'a closed mapper (a second turn on the same chat)' do
    it 'maps nothing after the run it projected has ended' do
      mapper.chunk(chunk(content: 'First turn.'))
      mapper.message(assistant_message(content: 'First turn.'))
      mapper.close

      expect(mapper.chunk(chunk(content: 'Second turn.'))).to eq([])
      expect(mapper.message(assistant_message(content: 'Second turn.'))).to eq([])
      expect(mapper.message(tool_message(content: 'result', tool_call_id: 'call_1'))).to eq([])
      expect(mapper.before_tool_call(tool_call(id: 'call_1', name: 'search', arguments: {}))).to eq([])
      expect(mapper.close).to eq([])
    end

    it 'does not leak the previous run ids into the next run stream' do
      first = mapper.chunk(chunk(content: 'First turn.')) + mapper.close

      mapper.chunk(chunk(content: 'Second turn.'))

      expect(types(first)).to eq(
        %w[STEP_STARTED TEXT_MESSAGE_START TEXT_MESSAGE_CONTENT TEXT_MESSAGE_END STEP_FINISHED]
      )
    end
  end

  describe 'tool progress snapshots' do
    let(:call) { tool_call(id: 'call_1', name: 'search', arguments: {}) }

    it 'replaces one activity per tool call with the latest reported values' do
      first = mapper.tool_progress(call, RubyLLM::Progress.new(value: 1, total: 3, message: 'Searching'))
      second = mapper.tool_progress(call, RubyLLM::Progress.new(value: 2, total: 3))
      expect(types(first + second)).to eq(%w[ACTIVITY_SNAPSHOT ACTIVITY_SNAPSHOT])
      expect(first.first.message_id).to eq('run-1:progress:call_1')
      expect(second.first.message_id).to eq(first.first.message_id)
      expect(second.first.replace).to be(true)
      expect(first.first.content).to eq('toolCallId' => 'call_1',
                                        'progress' => { 'value' => 1, 'total' => 3, 'message' => 'Searching' })
      schema_valid!(first + second)
    end

    it 'supports message-only updates without inventing a total or percentage' do
      events = mapper.tool_progress(call, RubyLLM::Progress.new(message: 'Waiting'))
      expect(events.first.content['progress']).to eq('message' => 'Waiting')
      schema_valid!(events)
    end

    it 'keeps identifiers and redacts progress values through the host policy' do
      redacted = described_class.new(thread_id: 't', run_id: 'r', redact: RubyLLM::AgUI::Redaction.method(:default))
      events = redacted.tool_progress(call, RubyLLM::Progress.new(value: 1, message: 'fixture-secret'))
      expect(events.first.content['toolCallId']).to eq('call_1')
      expect(events.first.content['progress']).to eq('value' => '[redacted]', 'message' => '[redacted]')
      expect(JSON.generate(events.map(&:to_h))).not_to include('fixture-secret')
      schema_valid!(events)
    end

    it 'does not emit empty updates, completed tool updates, or updates after close' do
      expect(mapper.tool_progress(call, RubyLLM::Progress.new)).to eq([])
      mapper.message(tool_message(content: 'done', tool_call_id: call.id))
      expect(mapper.tool_progress(call, RubyLLM::Progress.new(message: 'too late'))).to eq([])
      mapper.close
      other = tool_call(id: 'other', name: 'search', arguments: {})
      expect(mapper.tool_progress(other, RubyLLM::Progress.new(message: 'too late'))).to eq([])
    end
  end
end

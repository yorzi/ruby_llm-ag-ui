# frozen_string_literal: true

require 'rails_helper'

RSpec.describe 'Terminal sequence' do
  [RubyLLM::AgUI::Store::MemoryStore, RubyLLM::AgUI::Rails::ActiveRecordStore].each do |backend|
    {
      succeeded: ->(chat) { chat.reply(content: 'hi') },
      cancelled: :cancel!.to_proc,
      failed: ->(chat) { chat.fail!(Timeout::Error.new('offline')) },
      interrupted: ->(chat) { chat.await([{ id: 'c', name: 'pick', arguments: {} }]) }
    }.each do |status, finish|
      it "preserves the #{status} sequence and revision on #{backend}" do
        chat = FakeChat.new do |fake|
          fake.stream(content: 'hi')
          finish.call(fake)
        end
        input = RubyLLM::AgUI::Input.parse({ 'threadId' => 'orders', 'runId' => status.to_s, 'messages' => [] })
        store = backend.new
        options = { scope: 'test', input: input, store: store, chat: chat }
        output = StringIO.new
        live = RubyLLM::AgUI::Run.new(**options).stream(to: output)
        saved = store.find(scope: 'test', thread_id: 'orders', run_id: status.to_s)
        replay = RubyLLM::AgUI::Run.new(**options).stream(to: StringIO.new)

        expect([live, saved, replay]).to all(have_attributes(status: live.status, revision: live.revision,
                                                             sequence: decode_sse(output).size))
        expect(live.status.to_s).to eq(status.to_s)
      end
    end
  end
end

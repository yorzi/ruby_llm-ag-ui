# frozen_string_literal: true

require 'forwardable'

module AgUiDemo
  # RubyLLM re-enters this method after each answer. Produce only a draft.
  class DraftReplacement < RubyLLM::Tool
    attr_reader :draft

    def execute
      item = ask('Which item needs replacing?', choices: %w[cup plate])
      return 'Declined' unless item

      details = ask('How many and where?') do
        integer :quantity
        string :destination
      end
      return 'Declined' unless details
      return 'Invalid quantity' unless (1..10).cover?(details.fetch(:quantity))

      @draft = details.transform_keys(&:to_s).merge('item' => item).freeze
    end
  end

  # This separate call owns the only effect. A real host would persist the key
  # and the order change in one transaction and authorize against its actor.
  class ApplyReplacement < RubyLLM::Tool
    requires_approval

    def initialize(host)
      super()
      @host = host
    end

    def execute(item:, quantity:, destination:, tool_call: nil)
      @host.apply(tool_call.id, 'item' => item, 'quantity' => quantity, 'destination' => destination)
    end
  end

  # Only the two assistant calls are scripted. RubyLLM owns both pauses,
  # answer validation, tool re-entry, denial and approval.
  class ReplacementChat < Chat
    extend Forwardable

    def_delegators :@engine, :before_tool_call, :after_message, :after_tool_progress, :pending_questions,
                   :waiting?, :answer, :approve, :decline
    def_delegators :@builder, :draft

    def initialize
      super('replacement')
      @builder = DraftReplacement.new
      @change = ApplyReplacement.new(self)
      @applied = {}
      config = RubyLLM::Configuration.new
      config.openai_api_key = 'offline-fixture'
      @engine = RubyLLM::Context.new(config).chat(model: 'fixture', provider: :openai, assume_model_exists: true)
      @engine.with_tools(@builder, @change)
    end

    def complete
      raise RubyLLM::CancelledError if @abandoned

      @turns += 1
      enqueue(@builder, {}) if @turns == 1
      raise RubyLLM::CancelledError if @control_lock.synchronize { @cancelled }

      @engine.run_tools
      return unless draft && !@submitted

      @submitted = true
      enqueue(@change, draft)
    rescue RubyLLM::CancelledError
      # A cancelled chat can still hold a previously approved RubyLLM call.
      # Retire this fixture so a later turn cannot apply that stale change.
      @abandoned = true
      raise
    end

    def apply(id, attributes)
      @control_lock.synchronize do
        raise RubyLLM::CancelledError if @cancelled
        raise 'Changed order' unless @submitted && draft == attributes

        @applied[id] ||= attributes
        @effects = @applied.size
      end
      'Replacement applied'
    end

    private

    def enqueue(tool, arguments)
      call = RubyLLM::ToolCall.new(id: SecureRandom.uuid, name: tool.name, arguments: arguments)
      @engine.add_message(role: :assistant, content: '', tool_calls: { call.id => call })
    end
  end
end

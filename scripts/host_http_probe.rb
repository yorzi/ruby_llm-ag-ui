# frozen_string_literal: true

require 'puma'
require 'net/http'

# Exercise the installed adapter through Puma, including Live response commits.
class HostHttpProbe
  def self.run(host)
    server = Puma::Server.new(host)
    server.add_tcp_listener('127.0.0.1', 0)
    server.run
    %w[/agent /core].each { |path| new(server.connected_ports.first, path).check }
  ensure
    server&.stop(true)
  end

  def initialize(port, path)
    @path = path
    @http = Net::HTTP.new('127.0.0.1', port, nil)
    @http.read_timeout = 5
  end

  def check
    thread = "http-text-#{@path}"
    body = { threadId: thread, runId: 'r', messages: [] }
    post(body.except(:messages), 400)
    post(body.merge(tools: [{ name: 'untyped' }]), 400)
    post(body, 200)
    retry_types = post(body, 200).pluck('type')
    abort 'unexpected replay' unless retry_types == %w[RUN_STARTED STATE_SNAPSHOT RUN_FINISHED]

    post(body.merge(state: { revision: 2 }), 409)
    check_counts(thread)
    check_expiry
    puts "HTTP_HOST_PASS: #{@path} Rails #{Rails.version} Puma #{Puma::Const::PUMA_VERSION} 400/200/409 and expiry"
  end

  private

  def check_counts(thread)
    stats = AgUiDemo::REGISTRY.stats('demo:alice', thread)
    abort "unexpected effects for #{@path}" unless stats[:turns] == 1 && stats[:effects].zero?
  end

  def check_expiry
    config = RubyLLM::AgUI.config
    original = config.clock
    now = Time.now.utc
    config.clock = -> { now }
    body = { threadId: "http-expiry-#{@path}", runId: 'ask', messages: [] }
    id = interrupt_id(body)

    now += config.interrupt_ttl + 1
    refuse_answers(body, id)
    check_counts(body[:threadId])
    abandon(body, id)
  ensure
    config.clock = original
  end

  def interrupt_id(body)
    post(body, 200, 'approval').last.dig('outcome', 'interrupts', 0, 'id') || abort('missing approval')
  end

  def refuse_answers(body, id)
    [true, false].each do |approved|
      entry = { interruptId: id, status: 'resolved', payload: { approved: approved } }
      post(body.merge(runId: "late-#{approved}", resume: [entry]), 409, 'approval')
    end
  end

  # The client may only cancel an expired interrupt, and that must free the
  # thread without running the tool.
  def abandon(body, id)
    entry = { interruptId: id, status: 'cancelled' }
    outcome = post(body.merge(runId: 'abandon', resume: [entry]), 200, 'approval').last['outcome']
    effects = AgUiDemo::REGISTRY.stats('demo:alice', body[:threadId])[:effects]
    abort "expired approval was not abandoned on #{@path}" unless outcome == { 'type' => 'success' } && effects.zero?
  end

  def post(body, expected, scenario = 'text')
    headers = { 'Content-Type' => 'application/json', 'Accept' => 'text/event-stream',
                'X-Demo-Actor' => 'alice', 'X-Demo-Scenario' => scenario }
    response = @http.post(@path, JSON.generate(body), headers)
    abort "#{@path} expected #{expected}, got #{response.code}" unless response.code.to_i == expected
    streaming = response.content_type == 'text/event-stream'
    abort "#{@path} unexpected content type" unless streaming == (expected == 200)

    response.body.lines.grep(/^data: /).map { |line| JSON.parse(line.delete_prefix('data: ')) }
  end
end

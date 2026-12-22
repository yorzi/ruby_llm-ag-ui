# frozen_string_literal: true

module RubyLLM
  module AgUI
    # Writes AG-UI events to any IO-like stream as Server-Sent Events.
    #
    # The stream is whatever the host is writing a response to: a Rack response
    # body, an ActionController::Live response, a socket, a StringIO in a test.
    # The gem does not own the transport, so it does not open connections,
    # buffer frames or choose how a host relays a background job to a client.
    # What it does own is the ordering and the framing of the events it writes.
    #
    # A dead stream is reported as a TransportError and the writer stays closed.
    # The reason is a transport truncation, not a run outcome: it is never
    # evidence that the work finished, succeeded or was cancelled.
    class SSEWriter
      # The media type an SSE response must be served as.
      CONTENT_TYPE = 'text/event-stream'

      # SSE responses must not be buffered by an intermediary.
      CACHE_CONTROL = 'no-cache'

      # Keep-alive for the proxies that need it. Puma itself does not.
      CONNECTION = 'keep-alive'

      # A response that streams must not be compressed, because compression
      # buffers and withholds the frames the client is waiting for.
      NO_TRANSFORM = 'no'

      # The number of events successfully written.
      attr_reader :events_written

      # The bytes successfully written.
      attr_reader :bytes_written

      def initialize(stream, encoder: nil, logger: nil)
        @stream = stream
        # The SDK encoder always writes SSE; its accept parameter only names the
        # media type, and this gem always serves text/event-stream.
        @encoder = encoder || ::AgUiProtocol::EventEncoder.new
        @logger = logger || RubyLLM::AgUI.config.logger
        @events_written = 0
        @bytes_written = 0
        @closed = false
      end

      # Whether an Accept header means the client can read an SSE stream.
      #
      # A host calls this before opening the stream. An explicit header that
      # cannot accept `text/event-stream` is a client that will not understand
      # the response, so the host should answer 406 instead of streaming. A zero
      # quality refuses that range; a more specific range overrides a wildcard.
      def self.accepts?(accept)
        return true if accept.nil? || accept.strip.empty?

        matches = accept.split(',').filter_map do |range|
          media_type, *parameters = range.downcase.split(';').map(&:strip)
          specificity = %w[*/* text/* text/event-stream].index(media_type)
          next if specificity.nil?

          [specificity, accept_quality(parameters)]
        end
        return false if matches.empty?

        matches.max.last.positive?
      end

      def self.accept_quality(parameters)
        quality = parameters.find { |parameter| parameter.split('=', 2).first.to_s.strip == 'q' }
        return 1.0 unless quality

        value = quality.split('=', 2).last.to_s.strip
        value.match?(/\A(?:0(?:\.\d{0,3})?|1(?:\.0{0,3})?)\z/) ? value.to_f : 0.0
      end
      private_class_method :accept_quality

      # The Content-Type for the response the host is about to open.
      def content_type
        @encoder.content_type
      end

      # The response headers a host should send before the first event.
      def headers
        self.class.headers(content_type)
      end

      # The response headers a host should send before the first event, for the
      # default media type. A host that mounts a run from a controller merges
      # these without having a stream yet.
      #
      # Rack 2.2's ETag middleware, in the default Rails stack, reads a whole
      # body to digest it and ignores no-cache. Last-Modified makes it pass each
      # event on, as ActionController::Live's own documentation advises.
      def self.headers(content_type = CONTENT_TYPE)
        {
          'Content-Type' => "#{content_type}; charset=utf-8",
          'Cache-Control' => CACHE_CONTROL,
          'Connection' => CONNECTION,
          'X-Accel-Buffering' => NO_TRANSFORM,
          'Last-Modified' => Time.now.httpdate
        }
      end

      # Encodes +event+ and writes it, then flushes so the client sees it now.
      # Returns the encoded frame.
      def write(event)
        raise TransportError, 'The event stream is closed.' if @closed

        frame = @encoder.encode(event)
        @stream.write(frame)
        flush
        @events_written += 1
        @bytes_written += frame.bytesize
        frame
      rescue StandardError => e
        raise unless transport_error?(e)

        # The client is gone. The class name is enough for the host log; the
        # message may embed a path or a socket address and is not echoed.
        @logger&.warn("[ruby_llm_ag_ui] the event stream failed: #{e.class}")
        @closed = true
        raise TransportError, "The event stream failed: #{e.class}"
      end

      # Pushes buffered bytes to the client. A no-op for a stream that cannot
      # flush, such as a Rack response body.
      def flush
        @stream.flush if @stream.respond_to?(:flush)
      end

      # Marks the stream closed. The host calls this once the run is over; a
      # later write raises.
      def close
        @closed = true
      end

      # Whether the stream can no longer take events.
      def closed?
        @closed
      end

      private

      def transport_error?(error)
        return true if error.is_a?(IOError) || error.is_a?(SystemCallError)
        return true if defined?(::Puma::ConnectionError) && error.is_a?(::Puma::ConnectionError)

        defined?(::ActionController::Live::ClientDisconnected) &&
          error.is_a?(::ActionController::Live::ClientDisconnected)
      end
    end
  end
end

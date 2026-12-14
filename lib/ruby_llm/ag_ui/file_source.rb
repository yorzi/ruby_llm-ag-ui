# frozen_string_literal: true

module RubyLLM
  module AgUI
    # An opaque provider handle in a typed user message. The SDK models only
    # data and URL sources, including in the return type of each source reader.
    class FileSource < ::AgUiProtocol::Core::Types::Model
      include Validation

      attr_reader :type, :value, :provider, :mime_type

      Types = ::AgUiProtocol::Core::Types
      PARTS = {
        'image' => Types::ImageInputContent,
        'audio' => Types::AudioInputContent,
        'video' => Types::VideoInputContent,
        'document' => Types::DocumentInputContent
      }.transform_values { |base| Class.new(base) { attr_reader :source } }.freeze
      private_constant :Types, :PARTS

      # Leave every other content type to the SDK.
      def self.build_part(part) # :nodoc:
        return part unless part.is_a?(Hash) && PARTS.key?(part['type'])

        source = part['source']
        return part unless source.is_a?(Hash) && source['type'] == 'file'

        PARTS.fetch(part['type']).new(source: new(source), metadata: part['metadata'])
      end

      def initialize(source)
        super()
        @type = 'file'
        @value = string!(source['value'], 'source.value')
        @provider = string!(source['provider'], 'source.provider') if source.key?('provider')
        @mime_type = string!(source['mimeType'], 'source.mimeType') if source.key?('mimeType')
      end

      # The protocol fields of the file reference.
      def to_h
        { type: type, value: value, provider: provider, mime_type: mime_type }.compact
      end
    end
  end
end

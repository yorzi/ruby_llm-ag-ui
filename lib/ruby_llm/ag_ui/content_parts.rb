# frozen_string_literal: true

module RubyLLM
  module AgUI
    # Normalize before building either SDK messages or the run identity.
    class ContentParts # :nodoc:
      include Validation

      MEDIA = %w[image audio video document].freeze
      PARTS = (MEDIA + ['text']).freeze
      SOURCES = %w[data url file].freeze

      def initialize(members)
        @members = members
      end

      def normalize(parts, path)
        parts.each_with_index.filter_map { |part, index| normalize_part(part, "#{path}[#{index}]") }
      end

      private

      def normalize_part(part, path)
        type = discriminator(part, path)
        return legacy(part, path) if type == 'binary'
        return @members.strip(path) unless PARTS.include?(type)

        member = type == 'text' ? 'text' : 'source'
        @members.close(part, %w[type id metadata] + [member], path)
        string!(part['id'], "#{path}.id") if part.key?('id')
        valid = type == 'text' ? string!(part['text'], "#{path}.text") : source(part['source'], "#{path}.source")
        part if valid
      end

      def discriminator(value, path)
        string!(object!(value, path)['type'], "#{path}.type")
      end

      def source(value, path)
        type = discriminator(value, path)
        return @members.strip(path) unless SOURCES.include?(type)

        fields = type == 'file' ? %w[type value mimeType provider] : %w[type value mimeType]
        @members.close(value, fields, path)
        string!(value['value'], "#{path}.value")
        string!(value['mimeType'], "#{path}.mimeType") if type == 'data' || value.key?('mimeType')
        string!(value['provider'], "#{path}.provider") if value.key?('provider')
        value
      end

      def legacy(part, path)
        part['mimeType'] = part.delete('mime_type') if part.key?('mime_type') && !part.key?('mimeType')
        part['filename'] = part.delete('fileName') if part.key?('fileName') && !part.key?('filename')
        convert(part, path)
      end

      def convert(part, path)
        @members.close(part, %w[type mimeType data url id filename], path)
        mime = string!(part['mimeType'], "#{path}.mimeType")
        kind = part.key?('data') ? 'data' : 'url'
        value = string!(part[kind], "#{path}.#{kind}")
        type = mime.partition('/').first
        type = 'document' unless MEDIA.include?(type)
        result = { 'type' => type, 'source' => { 'type' => kind, 'value' => value, 'mimeType' => mime } }
        result['metadata'] = { 'filename' => string!(part['filename'], "#{path}.filename") } if part.key?('filename')
        @members.converted(path)
        result
      end
    end
  end
end

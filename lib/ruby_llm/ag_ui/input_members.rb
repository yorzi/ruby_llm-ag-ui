# frozen_string_literal: true

module RubyLLM
  module AgUI
    # Only walks protocol objects. Open application JSON stays opaque.
    class InputMembers # :nodoc:
      include Validation

      COLLECTIONS = {
        'tools' => %w[name description parameters metadata],
        'context' => %w[description value],
        'resume' => %w[interruptId status payload metadata]
      }.freeze
      MESSAGE_KEYS = %w[id role content metadata subagentRunId].freeze
      ROLE_KEYS = {
        'assistant' => %w[name encryptedValue toolCalls],
        'activity' => %w[activityType],
        'tool' => %w[toolCallId error encryptedValue],
        'reasoning' => %w[encryptedValue]
      }.freeze

      def initialize(strict:, &warn)
        @strict = strict
        @warn = warn
        @parts = ContentParts.new(self)
      end

      def normalize(document)
        COLLECTIONS.each do |name, keys|
          document.fetch(name).each_with_index do |item, index|
            path = "#{name}[#{index}]"
            close(item, keys, path)
            metadata(item, path)
          end
        end
        document.fetch('messages').each_with_index { |item, index| message(item, "messages[#{index}]") }
      end

      def close(value, keys, path)
        object!(value, path)
        (value.keys - keys).sort.each do |key|
          strip("#{path}.#{key}")
          value.delete(key)
        end
        raise InvalidInputError, "#{path} contains a null member." if value.value?(nil)

        value
      end

      def strip(path)
        raise InvalidInputError, "Unknown member at #{path}." if @strict

        @warn.call("stripped unknown member at #{path}")
        nil
      end

      def converted(path)
        @warn.call("converted legacy binary content at #{path}")
      end

      private

      def metadata(value, path)
        object!(value['metadata'], "#{path}.metadata") if value.key?('metadata')
      end

      def message(item, path)
        role = object!(item, path)['role']
        close(item, MESSAGE_KEYS + ROLE_KEYS.fetch(role, %w[name encryptedValue]), path)
        attributes(item, path)
        calls(item['toolCalls'], path) if item.key?('toolCalls')
        return unless %w[user tool].include?(role) && item['content'].is_a?(Array)

        item['content'] = @parts.normalize(item['content'], "#{path}.content")
      end

      def attributes(item, path)
        metadata(item, path)
        %w[subagentRunId encryptedValue].each { |key| string!(item[key], "#{path}.#{key}") if item.key?(key) }
      end

      def calls(values, path)
        array!(values, "#{path}.toolCalls").each_with_index do |value, index|
          call(value, "#{path}.toolCalls[#{index}]")
        end
      end

      def call(value, path)
        close(value, %w[id type function encryptedValue metadata], path)
        metadata(value, path)
        identifier!(value['id'], "#{path}.id")
        raise InvalidInputError, "#{path}.type must be function." unless value['type'] == 'function'

        string!(value['encryptedValue'], "#{path}.encryptedValue") if value.key?('encryptedValue')
        function = close(value['function'], %w[name arguments], "#{path}.function")
        string!(function['name'], "#{path}.function.name")
        string!(function['arguments'], "#{path}.function.arguments")
      end
    end
  end
end

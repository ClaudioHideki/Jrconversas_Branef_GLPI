# frozen_string_literal: true

module JrcServiceDesk
  module BranefResolution
    class Workflow
      def initialize(source)
        @source = source
      end

      def call(protocol:, ticket:, attributes:, history:, solution:)
        key = "branef-resolution/#{protocol}"
        if solution
          label = protocol.end_with?('/plan') ? 'Descrição do chamado' : 'Registro de encerramento do atendente'
          history = "#{label}: #{solution}\n\n#{history}" if protocol.end_with?('/plan')
          history = "#{history}\n\n#{label}: #{solution}" unless protocol.end_with?('/plan')
        end
        if ticket
          ticket = @source.update(ticket, attributes, "#{key}/title")
          append_history(ticket, history, key)
        else
          first, *remaining = history_chunks(history)
          ticket = @source.create(attributes.merge('content' => first), "#{key}/create")
          append_history(ticket, remaining, key)
        end
        ticket
      end

      private

      def append_history(ticket, history, key)
        chunks = history.is_a?(Array) ? history : history_chunks(history)
        chunks.each_with_index { |content, index| @source.append(ticket, content, "#{key}/history/#{index}") }
      end

      def history_chunks(history)
        history.scan(/.{1,12000}/m)
      end
    end
  end
end

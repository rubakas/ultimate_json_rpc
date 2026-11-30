# frozen_string_literal: true

module UltimateJsonRpc
  module Transport
    class WebSocket
      attr_reader :server

      # +context+ is an optional callable that turns the Rack env of the
      # WebSocket handshake into the request context. Without it the context
      # is <tt>{ rack_env: env }</tt>.
      def initialize(server, context: nil)
        raise ArgumentError, "context must respond to #call" unless context.nil? || context.respond_to?(:call)

        @server = server
        @context = context
      end

      def on_message(data, context: nil)
        @server.handle(data.to_s, context:)
      end

      def call(env, socket)
        context = @context ? @context.call(env) : { rack_env: env }
        socket.on(:message) do |event|
          response = on_message(event.respond_to?(:data) ? event.data : event, context:)
          socket.send(response) if response
        end
      end

      def freeze
        @server.freeze
        super
      end
    end
  end
end

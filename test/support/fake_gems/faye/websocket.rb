# frozen_string_literal: true

# Minimal stand-in for the faye-websocket gem, so examples/websocket_server.ru
# can be exercised without the real dependency or a network connection.
module Faye
  class WebSocket
    Event = Struct.new(:data)

    class << self
      attr_reader :last

      def websocket?(env) = env["HTTP_UPGRADE"] == "websocket"

      def new(env)
        @last = super
      end
    end

    attr_reader :sent

    def initialize(_env)
      @handlers = {}
      @sent = []
    end

    def on(event, &block) = @handlers[event] = block
    def send(data) = @sent << data
    def receive(data) = @handlers.fetch(:message).call(Event.new(data))
    def rack_response = [-1, {}, []]
  end
end

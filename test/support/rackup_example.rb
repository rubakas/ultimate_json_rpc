# frozen_string_literal: true

# Loads a rackup file the way `rackup` would and sends it one JSON-RPC request,
# over HTTP and, when the app accepts WebSocket upgrades, over a socket too.
#
# Usage: ruby -Ilib test/support/rackup_example.rb examples/rack_server.ru

require "stringio"

# The one piece of the rackup DSL the examples use.
class Builder
  attr_reader :app

  def run(app) = @app = app
end

path = ARGV.fetch(0)
builder = Builder.new
builder.instance_eval(File.read(path), path)

request = '{"jsonrpc":"2.0","method":"add","params":[2,3],"id":1}'
http_env = { "REQUEST_METHOD" => "POST", "CONTENT_TYPE" => "application/json", "rack.input" => StringIO.new(request) }
status, _headers, body = builder.app.call(http_env)
puts "http #{status} #{body.first}"

if defined?(Faye::WebSocket)
  builder.app.call(http_env.merge("HTTP_UPGRADE" => "websocket"))
  socket = Faye::WebSocket.last
  socket.receive(request)
  puts "websocket #{socket.sent.first}"
end

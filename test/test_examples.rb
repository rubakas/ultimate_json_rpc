# frozen_string_literal: true

require "test_helper"
require "English"
require "json"
require "support/subprocess_helper"

# Every file in examples/ is run, so the examples cannot drift from the code.
class TestExamples < Minitest::Test
  include SubprocessHelper

  EXAMPLES = File.join(ROOT, "examples")
  RACKUP = File.join(ROOT, "test/support/rackup_example.rb")
  FAKE_GEMS = File.join(ROOT, "test/support/fake_gems")
  COVERED = %w[error_handling.rb mcp_server.rb multi_namespace.rb rack_server.ru testing_patterns.rb
               websocket_server.ru].freeze

  %w[error_handling multi_namespace testing_patterns].each do |name|
    define_method("test_#{name}_runs") do
      output, success = run_ruby(File.join(EXAMPLES, "#{name}.rb"))

      assert success, "examples/#{name}.rb failed:\n#{output}"
      refute_empty output
    end
  end

  def test_mcp_server_completes_a_client_session
    responses = mcp_session(
      { "id" => 1, "method" => "initialize",
        "params" => { "protocolVersion" => "2024-11-05", "capabilities" => {},
                      "clientInfo" => { "name" => "test", "version" => "1" } } },
      { "method" => "notifications/initialized" },
      { "id" => 2, "method" => "tools/list", "params" => {} },
      { "id" => 3, "method" => "tools/call", "params" => { "name" => "add", "arguments" => { "a" => 2, "b" => 3 } } }
    )

    assert_equal([1, 2, 3], responses.map { |r| r["id"] })
    assert(responses.none? { |r| r.key?("error") }, responses.inspect)
    assert_equal "5", responses.last.dig("result", "content", 0, "text")
  end

  def test_mcp_server_tells_the_client_why_a_tool_failed
    response = mcp_session(
      { "id" => 1, "method" => "tools/call", "params" => { "name" => "divide", "arguments" => { "a" => 1, "b" => 0 } } }
    ).first

    assert response.dig("result", "isError")
    assert_match(/division by zero/i, response.dig("result", "content", 0, "text"))
  end

  def test_rack_server_answers_a_request
    output, success = run_ruby(RACKUP, File.join(EXAMPLES, "rack_server.ru"))

    assert success, output
    assert_equal 5, JSON.parse(output[/^http 200 (.*)$/, 1])["result"]
  end

  def test_websocket_server_answers_over_http_and_websocket
    output, success = run_ruby("-I#{FAKE_GEMS}", RACKUP, File.join(EXAMPLES, "websocket_server.ru"))

    assert success, output
    assert_match(/^http 200 WebSocket JSON-RPC server/, output)
    assert_equal 5, JSON.parse(output[/^websocket (.*)$/, 1])["result"]
  end

  def test_every_example_is_covered
    assert_equal COVERED, Dir.children(EXAMPLES).sort, "add a test here for each new example"
  end

  private

  def mcp_session(*messages)
    input = messages.map { |message| JSON.generate({ "jsonrpc" => "2.0" }.merge(message)) }.join("\n")
    output, success = run_ruby(File.join(EXAMPLES, "mcp_server.rb"), stdin: input)

    assert success, "examples/mcp_server.rb failed:\n#{output}"
    output.lines.map { |line| JSON.parse(line) }
  end
end

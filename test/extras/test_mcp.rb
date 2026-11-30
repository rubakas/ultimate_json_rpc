# frozen_string_literal: true

require "test_helper"
require "ultimate_json_rpc/extras/mcp"
require "json"

# Helper used by all MCP test classes
module MCPTestHelper
  private

  def mcp_call(mcp, method, params = nil)
    mcp_server = mcp.instance_variable_get(:@mcp_server)
    request = { "jsonrpc" => "2.0", "method" => method, "id" => 1 }
    request["params"] = params if params
    JSON.parse(mcp_server.handle(JSON.generate(request)))["result"]
  end

  def mcp_notify(mcp, method)
    mcp_server = mcp.instance_variable_get(:@mcp_server)
    request = { "jsonrpc" => "2.0", "method" => method }
    mcp_server.handle(JSON.generate(request))
  end
end

class TestMCPInitialize < Minitest::Test
  include MCPTestHelper

  def test_initialize_returns_protocol_version
    result = mcp_call(build_mcp, "initialize")

    assert_equal "2024-11-05", result["protocolVersion"]
  end

  def test_initialize_returns_tools_capability
    result = mcp_call(build_mcp, "initialize")

    assert result["capabilities"].key?("tools")
  end

  def test_initialize_returns_server_info
    result = mcp_call(build_mcp(name: "Test API", version: "2.0"), "initialize")

    assert_equal "Test API", result["serverInfo"]["name"]
    assert_equal "2.0", result["serverInfo"]["version"]
  end

  def test_initialize_defaults_server_info
    result = mcp_call(build_mcp, "initialize")

    assert_equal "UltimateJsonRpc MCP Server", result["serverInfo"]["name"]
    assert_equal "0.0.0", result["serverInfo"]["version"]
  end

  private

  def build_mcp(name: nil, version: nil)
    server = UltimateJsonRpc::Server.new(name:, version:)
    server.expose(Calculator)
    UltimateJsonRpc::Extras::MCP.new(server)
  end
end

class TestMCPToolsList < Minitest::Test
  include MCPTestHelper

  def test_tools_list_returns_methods
    mcp = build_mcp
    result = mcp_call(mcp, "tools/list")
    names = result["tools"].map { |t| t["name"] }

    assert_includes names, "add"
    assert_includes names, "divide"
  end

  def test_tool_has_name_and_input_schema
    mcp = build_mcp
    result = mcp_call(mcp, "tools/list")
    add_tool = result["tools"].find { |t| t["name"] == "add" }

    assert_equal "add", add_tool["name"]
    assert_equal "object", add_tool["inputSchema"]["type"]
  end

  def test_tool_includes_description
    server = UltimateJsonRpc::Server.new
    server.expose_method("ping", description: "Health check") { "pong" }
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/list")
    ping_tool = result["tools"].find { |t| t["name"] == "ping" }

    assert_equal "Health check", ping_tool["description"]
  end

  def test_tool_schema_includes_required_params
    mcp = build_mcp
    result = mcp_call(mcp, "tools/list")
    add_tool = result["tools"].find { |t| t["name"] == "add" }

    assert_includes add_tool["inputSchema"]["required"], "left"
    assert_includes add_tool["inputSchema"]["required"], "right"
  end

  def test_tool_schema_includes_param_types
    server = UltimateJsonRpc::Server.new
    server.expose_method("double", params_schema: { n: { "type" => "number" } }) { |n| n * 2 }
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/list")
    tool = result["tools"].find { |t| t["name"] == "double" }

    assert_equal "number", tool["inputSchema"]["properties"]["n"]["type"]
  end

  def test_tool_with_keyword_params
    server = UltimateJsonRpc::Server.new
    server.expose(Greeter.new("Hi"))
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/list")
    greet_tool = result["tools"].find { |t| t["name"] == "greet" }

    assert_includes greet_tool["inputSchema"]["required"], "name"
  end

  def test_zero_param_tool_has_input_schema
    server = UltimateJsonRpc::Server.new
    server.expose_method("ping") { "pong" }
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/list")
    ping_tool = result["tools"].find { |t| t["name"] == "ping" }

    assert_equal({ "type" => "object" }, ping_tool["inputSchema"])
  end

  def test_mcp_methods_not_in_tools_list
    mcp = build_mcp
    result = mcp_call(mcp, "tools/list")
    names = result["tools"].map { |t| t["name"] }

    refute_includes names, "initialize"
    refute_includes names, "tools/list"
    refute_includes names, "tools/call"
  end

  def test_namespaced_tools
    server = UltimateJsonRpc::Server.new
    server.expose(Calculator, namespace: "math")
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/list")
    names = result["tools"].map { |t| t["name"] }

    assert_includes names, "math.add"
  end

  private

  def build_mcp
    server = UltimateJsonRpc::Server.new
    server.expose(Calculator)
    UltimateJsonRpc::Extras::MCP.new(server)
  end
end

class TestMCPToolsCall < Minitest::Test
  include MCPTestHelper

  def test_call_positional_method
    mcp = build_mcp
    result = mcp_call(mcp, "tools/call", { "name" => "add", "arguments" => { "left" => 2, "right" => 3 } })

    assert_equal [{ "type" => "text", "text" => "5" }], result["content"]
  end

  def test_call_keyword_method
    server = UltimateJsonRpc::Server.new
    server.expose(Greeter.new("Hi"))
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/call", { "name" => "greet", "arguments" => { "name" => "Alice" } })

    assert_equal "Hi, Alice!", result["content"][0]["text"]
  end

  def test_call_returns_string_result
    server = UltimateJsonRpc::Server.new
    server.expose_method("hello") { "world" }
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/call", { "name" => "hello" })

    assert_equal "world", result["content"][0]["text"]
  end

  def test_call_returns_complex_result_as_json
    server = UltimateJsonRpc::Server.new
    server.expose_method("info") { { "status" => "ok", "count" => 42 } }
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/call", { "name" => "info" })
    parsed = JSON.parse(result["content"][0]["text"])

    assert_equal "ok", parsed["status"]
    assert_equal 42, parsed["count"]
  end

  def test_call_nonexistent_method_returns_error
    mcp = build_mcp
    result = mcp_call(mcp, "tools/call", { "name" => "nonexistent" })

    assert_equal true, result["isError"]
    assert_match(/not found/i, result["content"][0]["text"])
  end

  def test_call_nonexistent_method_with_arguments_returns_error
    mcp = build_mcp
    result = mcp_call(mcp, "tools/call", { "name" => "nonexistent", "arguments" => { "x" => 1 } })

    assert_equal true, result["isError"]
  end

  def test_call_with_empty_arguments
    server = UltimateJsonRpc::Server.new
    server.expose_method("ping") { "pong" }
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/call", { "name" => "ping" })

    assert_equal "pong", result["content"][0]["text"]
  end

  def test_call_goes_through_middleware
    server = UltimateJsonRpc::Server.new
    server.expose(Calculator)
    called = false
    server.use { |_req, nxt| called = true; nxt.call } # rubocop:disable Style/Semicolon
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    mcp_call(mcp, "tools/call", { "name" => "add", "arguments" => { "left" => 1, "right" => 2 } })

    assert called
  end

  def test_call_method_returning_nil
    server = UltimateJsonRpc::Server.new
    server.expose_method("void") { nil }
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/call", { "name" => "void" })

    assert_equal "null", result["content"][0]["text"]
    refute result.key?("isError")
  end

  def test_call_with_nil_positional_argument
    server = UltimateJsonRpc::Server.new
    server.expose_method("identity", &:inspect)
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/call", { "name" => "identity", "arguments" => { "arg" => nil } })

    assert_equal "nil", result["content"][0]["text"]
  end

  def test_call_missing_required_positional_argument
    mcp = build_mcp
    result = mcp_call(mcp, "tools/call", { "name" => "add", "arguments" => { "left" => 2 } })

    assert_equal true, result["isError"]
  end

  def test_call_with_namespaced_method
    server = UltimateJsonRpc::Server.new
    server.expose(Calculator, namespace: "math")
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    result = mcp_call(mcp, "tools/call", { "name" => "math.add", "arguments" => { "left" => 5, "right" => 3 } })

    assert_equal "8", result["content"][0]["text"]
  end

  private

  def build_mcp
    server = UltimateJsonRpc::Server.new
    server.expose(Calculator)
    UltimateJsonRpc::Extras::MCP.new(server)
  end
end

class TestMCPUniqueCallIds < Minitest::Test
  include MCPTestHelper

  def test_sequential_tool_calls_produce_different_ids
    server = UltimateJsonRpc::Server.new
    server.expose(Calculator)
    mcp = UltimateJsonRpc::Extras::MCP.new(server)
    mcp_server = mcp.instance_variable_get(:@mcp_server)

    ids = 2.times.map do
      request = { "jsonrpc" => "2.0", "method" => "tools/call",
                  "params" => { "name" => "add", "arguments" => { "left" => 1, "right" => 2 } }, "id" => 1 }
      mcp_server.handle(JSON.generate(request))
      mcp.instance_variable_get(:@call_id)
    end

    assert_equal 2, ids.uniq.size, "Expected sequential tool calls to produce different IDs"
  end
end

class TestMCPFreezes < Minitest::Test
  include MCPTestHelper

  def test_freezes_server_on_init
    server = UltimateJsonRpc::Server.new
    server.expose(Calculator)
    UltimateJsonRpc::Extras::MCP.new(server)

    assert_predicate server, :frozen?
  end
end

class TestMCPLifecycle < Minitest::Test
  include MCPTestHelper

  def test_running_returns_false_before_run
    server = UltimateJsonRpc::Server.new
    server.expose(Calculator)
    mcp = UltimateJsonRpc::Extras::MCP.new(server)

    refute mcp.running?
  end

  def test_stop_before_run_does_not_raise
    server = UltimateJsonRpc::Server.new
    server.expose(Calculator)
    mcp = UltimateJsonRpc::Extras::MCP.new(server)

    assert_nil mcp.stop
  end
end

class TestMCPNotifications < Minitest::Test
  include MCPTestHelper

  def test_initialized_notification
    server = UltimateJsonRpc::Server.new
    server.expose(Calculator)
    mcp = UltimateJsonRpc::Extras::MCP.new(server)

    assert_nil mcp_notify(mcp, "notifications/initialized")
  end
end

# Real clients send params with every lifecycle message; the handlers must accept them.
class TestMCPClientParams < Minitest::Test
  include MCPTestHelper

  CLIENT_INIT = {
    "protocolVersion" => "2024-11-05",
    "capabilities" => { "roots" => { "listChanged" => true } },
    "clientInfo" => { "name" => "test-client", "version" => "1.0" }
  }.freeze
  META = { "_meta" => { "progressToken" => "abc" } }.freeze

  def test_initialize_accepts_client_params
    result = mcp_call(build_mcp, "initialize", CLIENT_INIT)

    assert_equal "2024-11-05", result["protocolVersion"]
  end

  def test_tools_list_accepts_cursor_and_meta
    result = mcp_call(build_mcp, "tools/list", META.merge("cursor" => "page-2"))

    assert_includes result["tools"].map { |t| t["name"] }, "add"
  end

  def test_tools_call_accepts_meta
    params = META.merge("name" => "add", "arguments" => { "left" => 2, "right" => 3 })
    result = mcp_call(build_mcp, "tools/call", params)

    assert_equal [{ "type" => "text", "text" => "5" }], result["content"]
  end

  def test_full_handshake_over_stdio
    messages = [
      { "jsonrpc" => "2.0", "id" => 1, "method" => "initialize", "params" => CLIENT_INIT },
      { "jsonrpc" => "2.0", "method" => "notifications/initialized", "params" => META },
      { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list", "params" => {} },
      { "jsonrpc" => "2.0", "id" => 3, "method" => "tools/call",
        "params" => { "name" => "add", "arguments" => { "left" => 2, "right" => 3 } } }
    ]
    output = StringIO.new
    build_mcp(input: StringIO.new(messages.map { |m| JSON.generate(m) }.join("\n")), output:).run
    responses = output.string.lines.map { |line| JSON.parse(line) }

    assert_equal([1, 2, 3], responses.map { |r| r["id"] })
    assert(responses.none? { |r| r.key?("error") }, "handshake returned an error: #{responses.inspect}")
    assert_equal "5", responses.last.dig("result", "content", 0, "text")
  end

  private

  def build_mcp(**)
    server = UltimateJsonRpc::Server.new
    server.expose(Calculator)
    UltimateJsonRpc::Extras::MCP.new(server, **)
  end
end

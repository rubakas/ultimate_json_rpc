# frozen_string_literal: true

require "test_helper"
require "json"
require "ultimate_json_rpc/extras/rate_limit"

module ContextTestHelper
  private

  def request_json(method, id: 1) = JSON.generate({ "jsonrpc" => "2.0", "method" => method, "id" => id })

  def batch_json(method, count)
    JSON.generate(Array.new(count) { |i| { "jsonrpc" => "2.0", "method" => method, "id" => i } })
  end

  def result(json) = JSON.parse(json)["result"]
  def results(json) = JSON.parse(json).sort_by { |r| r["id"] }.map { |r| r["result"] }
end

# The transport seeds request.context through handle / handle_parsed.
class TestContextSeeding < Minitest::Test
  include ContextTestHelper

  def setup
    @seen = []
    @server = UltimateJsonRpc::Server.new
    @server.use do |request, next_call|
      @seen << request.context
      next_call.call
    end
    @server.expose_method("ping") { "pong" }
  end

  def test_context_is_empty_by_default
    @server.handle(request_json("ping"))

    assert_equal [{}], @seen
  end

  def test_handle_seeds_request_context
    @server.handle(request_json("ping"), context: { user: "alice" })

    assert_equal [{ user: "alice" }], @seen
  end

  def test_handle_parsed_seeds_request_context
    @server.handle_parsed(JSON.parse(request_json("ping")), context: { user: "alice" })

    assert_equal [{ user: "alice" }], @seen
  end

  def test_call_alias_accepts_context
    @server.call(request_json("ping"), context: { user: "alice" })

    assert_equal [{ user: "alice" }], @seen
  end

  def test_every_batch_item_is_seeded
    @server.handle(batch_json("ping", 3), context: { user: "alice" })

    assert_equal [{ user: "alice" }] * 3, @seen
  end

  def test_request_context_is_a_copy_of_the_seed
    seed = { user: "alice" }
    @server.use do |request, next_call|
      request.context[:stamp] = request.id
      next_call.call
    end

    @server.handle(batch_json("ping", 2), context: seed)

    assert_equal({ user: "alice" }, seed)
    assert_equal([0, 1], @seen.map { |context| context[:stamp] })
    refute_same @seen[0], @seen[1]
  end

  def test_concurrent_batch_items_are_seeded
    server = UltimateJsonRpc::Server.new(concurrent_batches: true)
    server.expose_method("who") { UltimateJsonRpc.current_request.context[:user] }

    assert_equal %w[alice alice alice], results(server.handle(batch_json("who", 3), context: { user: "alice" }))
  end

  def test_context_must_be_a_hash
    assert_raises(ArgumentError) { @server.handle(request_json("ping"), context: "alice") }
    assert_raises(ArgumentError) { @server.handle_parsed({}, context: [:alice]) }
    assert_empty @seen
  end
end

# Exposed methods reach the request through UltimateJsonRpc.current_request.
class TestCurrentRequest < Minitest::Test
  include ContextTestHelper

  module Account
    def self.whoami = UltimateJsonRpc.current_request.context[:user]
    def self.method_name = UltimateJsonRpc.current_request.method_name
    def self.fail = raise("boom")
    def self.from_thread = Thread.new { UltimateJsonRpc.current_request.context[:user] }.value
  end

  def setup
    @server = UltimateJsonRpc::Server.new.expose(Account)
  end

  def test_nil_outside_a_dispatch
    assert_nil UltimateJsonRpc.current_request
  end

  def test_method_reads_context_seeded_by_the_transport
    assert_equal "alice", result(@server.handle(request_json("whoami"), context: { user: "alice" }))
  end

  def test_method_reads_context_written_by_middleware
    @server.use do |request, next_call|
      request.context[:user] = "bob"
      next_call.call
    end

    assert_equal "bob", result(@server.handle(request_json("whoami")))
  end

  def test_exposes_the_request_itself
    assert_equal "method_name", result(@server.handle(request_json("method_name")))
  end

  def test_available_inside_middleware
    seen = nil
    @server.use do |request, next_call|
      seen = UltimateJsonRpc.current_request.equal?(request)
      next_call.call
    end
    @server.handle(request_json("whoami"))

    assert seen
  end

  def test_cleared_after_dispatch
    @server.handle(request_json("whoami"), context: { user: "alice" })

    assert_nil UltimateJsonRpc.current_request
  end

  def test_cleared_after_a_failing_method
    @server.handle(request_json("fail"))

    assert_nil UltimateJsonRpc.current_request
  end

  def test_visible_with_a_timeout_configured
    server = UltimateJsonRpc::Server.new(timeout: 5).expose(Account)

    assert_equal "alice", result(server.handle(request_json("whoami"), context: { user: "alice" }))
  end

  def test_visible_from_a_thread_started_by_the_method
    assert_equal "alice", result(@server.handle(request_json("from_thread"), context: { user: "alice" }))
  end

  def test_concurrent_batch_items_each_see_their_own_request
    server = UltimateJsonRpc::Server.new(concurrent_batches: true)
    server.expose_method("my_id") do
      sleep 0.01
      UltimateJsonRpc.current_request.id
    end

    assert_equal [0, 1, 2, 3], results(server.handle(batch_json("my_id", 4)))
  end

  def test_nested_server_restores_the_outer_request
    inner = UltimateJsonRpc::Server.new.expose(Account)
    outer = UltimateJsonRpc::Server.new
    outer.expose_method("outer") do
      nested = result(inner.handle(request_json("whoami"), context: { user: "inner" }))
      [nested, UltimateJsonRpc.current_request.context[:user]]
    end

    assert_equal %w[inner outer], result(outer.handle(request_json("outer"), context: { user: "outer" }))
  end
end

# What the plumbing is for: per-caller decisions without thread-locals.
class TestContextDrivenFeatures < Minitest::Test
  include ContextTestHelper

  def setup
    @server = UltimateJsonRpc::Server.new
    @server.expose_method("admin.reset") { "done" }
  end

  def test_authorize_sees_the_seeded_caller
    @server.authorize("admin.*") { |request| request.context[:role] == :admin }

    allowed = JSON.parse(@server.handle(request_json("admin.reset"), context: { role: :admin }))
    denied = JSON.parse(@server.handle(request_json("admin.reset"), context: { role: :guest }))

    assert_equal "done", allowed["result"]
    assert_equal 403, denied["error"]["code"]
  end

  def test_rate_limiter_keys_on_the_seeded_caller
    UltimateJsonRpc::Extras::RateLimiter.new(@server, max: 1, period: 60, key: :api_key)
    call = ->(key) { JSON.parse(@server.handle(request_json("admin.reset"), context: { api_key: key })) }

    assert_equal "done", call.call("a")["result"]
    assert_equal 429, call.call("a")["error"]["code"]
    assert_equal "done", call.call("b")["result"]
  end
end

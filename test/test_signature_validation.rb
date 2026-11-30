# frozen_string_literal: true

require "test_helper"
require "json"

module SignatureTestHelper
  private

  def call(server, method, params = :omit)
    request = { "jsonrpc" => "2.0", "method" => method, "id" => 1 }
    request["params"] = params unless params == :omit
    JSON.parse(server.handle(JSON.generate(request)))
  end

  def error_code(server, method, params = :omit) = call(server, method, params).dig("error", "code")
  def error_data(server, method, params = :omit) = call(server, method, params).dig("error", "data")
end

module SignatureService
  @calls = 0

  class << self
    attr_accessor :calls

    def two(left, right) = left + right
    def optional(left, right = 10) = left + right
    def splat(first, *rest) = [first, *rest]
    def keywords(name:, greeting: "Hello") = "#{greeting}, #{name}"
    def mixed(pos, key:) = [pos, key]
    def open_keywords(**opts) = opts.keys.map(&:to_s)
    def none = "ok"

    def counted(value)
      @calls += 1
      value
    end
  end
end

# Params are rejected before the method runs when they cannot match its signature.
class TestSignatureValidation < Minitest::Test
  include SignatureTestHelper

  def setup
    SignatureService.calls = 0
    @server = UltimateJsonRpc::Server.new(expose_errors: true).expose(SignatureService)
  end

  def test_too_few_positional_arguments
    assert_equal(-32_602, error_code(@server, "two", [1]))
    assert_equal "wrong number of arguments (given 1, expected 2)", error_data(@server, "two", [1])
  end

  def test_too_many_positional_arguments
    assert_equal(-32_602, error_code(@server, "two", [1, 2, 3]))
  end

  def test_omitted_params_for_method_with_required_arguments
    assert_equal(-32_602, error_code(@server, "two"))
    assert_equal "wrong number of arguments (given 0, expected 2)", error_data(@server, "two")
  end

  def test_optional_argument_range
    assert_equal 11, call(@server, "optional", [1])["result"]
    assert_equal 3, call(@server, "optional", [1, 2])["result"]
    assert_equal "wrong number of arguments (given 3, expected 1..2)", error_data(@server, "optional", [1, 2, 3])
  end

  def test_splat_accepts_any_number_above_required
    assert_equal [1, 2, 3], call(@server, "splat", [1, 2, 3])["result"]
    assert_equal "wrong number of arguments (given 0, expected 1+)", error_data(@server, "splat", [])
  end

  def test_missing_required_keyword
    assert_equal(-32_602, error_code(@server, "keywords", { "greeting" => "Hi" }))
    assert_equal "missing keyword: :name", error_data(@server, "keywords", { "greeting" => "Hi" })
  end

  def test_unknown_keyword
    params = { "name" => "World", "extra" => 1 }

    assert_equal(-32_602, error_code(@server, "keywords", params))
    assert_equal "unknown keyword: extra", error_data(@server, "keywords", params)
  end

  def test_optional_keyword_may_be_omitted
    assert_equal "Hello, World", call(@server, "keywords", { "name" => "World" })["result"]
  end

  def test_positional_params_for_keyword_only_method
    assert_equal(-32_602, error_code(@server, "keywords", ["World"]))
  end

  def test_named_params_for_positional_method
    assert_equal(-32_602, error_code(@server, "two", { "left" => 1, "right" => 2 }))
  end

  def test_named_params_cannot_satisfy_a_required_positional_argument
    assert_equal(-32_602, error_code(@server, "mixed", { "key" => 1 }))
  end

  def test_keyrest_accepts_arbitrary_keywords
    assert_equal %w[a b], call(@server, "open_keywords", { "a" => 1, "b" => 2 })["result"]
  end

  def test_arguments_for_method_without_parameters
    assert_equal "ok", call(@server, "none")["result"]
    assert_equal "ok", call(@server, "none", [])["result"]
    assert_equal(-32_602, error_code(@server, "none", [1]))
  end

  def test_method_is_not_invoked_when_params_do_not_match
    call(@server, "counted", [1, 2])
    call(@server, "counted", { "value" => 1 })

    assert_equal 0, SignatureService.calls
  end
end

# The reason the check is done up front: an ArgumentError raised by the method's
# own code is a server bug, whatever its message says.
class TestArgumentErrorRaisedInsideMethod < Minitest::Test
  include SignatureTestHelper

  def setup
    @server = UltimateJsonRpc::Server.new(expose_errors: true)
  end

  def test_nested_call_with_wrong_arity_is_an_internal_error
    @server.expose_method("nested", -> { [1].first(1, 2, 3) })

    assert_equal(-32_603, error_code(@server, "nested"))
    assert_match(/wrong number of arguments/, error_data(@server, "nested"))
  end

  def test_nested_call_missing_a_keyword_is_an_internal_error
    helper = ->(required:) { required }
    @server.expose_method("nested", -> { helper.call })

    assert_equal(-32_603, error_code(@server, "nested"))
    assert_match(/missing keyword/, error_data(@server, "nested"))
  end

  def test_explicitly_raised_argument_error_is_an_internal_error
    @server.expose_method("explicit") { raise ArgumentError, "wrong number of arguments (given 1, expected 2)" }

    assert_equal(-32_603, error_code(@server, "explicit"))
  end
end

class TestSignatureValidationByCallableKind < Minitest::Test
  include SignatureTestHelper

  class Doubler
    def call(value) = value * 2
  end

  def setup
    @server = UltimateJsonRpc::Server.new(expose_errors: true)
  end

  def test_lambda_arity_is_strict
    @server.expose_method("double", ->(value) { value * 2 })

    assert_equal 4, call(@server, "double", [2])["result"]
    assert_equal(-32_602, error_code(@server, "double", [2, 3]))
    assert_equal(-32_602, error_code(@server, "double"))
  end

  def test_block_keeps_lenient_positional_arity
    @server.expose_method("first") { |first, second| [first, second] }

    assert_equal [1, nil], call(@server, "first", [1])["result"]
    assert_equal [1, 2], call(@server, "first", [1, 2, 3])["result"]
  end

  def test_block_keywords_are_still_checked
    @server.expose_method("greet") { |name:| "Hello, #{name}" }

    assert_equal(-32_602, error_code(@server, "greet", {}))
    assert_equal(-32_602, error_code(@server, "greet", { "name" => "World", "extra" => 1 }))
  end

  def test_callable_object_is_checked_against_its_call_method
    @server.expose_method("double", Doubler.new)

    assert_equal 4, call(@server, "double", [2])["result"]
    assert_equal(-32_602, error_code(@server, "double", [2, 3]))
  end

  def test_native_method_with_fixed_arity
    @server.expose_method("sqrt", Math.method(:sqrt))

    assert_in_delta 3.0, call(@server, "sqrt", [9])["result"]
    assert_equal(-32_602, error_code(@server, "sqrt", [9, 4]))
  end

  def test_native_method_with_opaque_signature_still_reports_invalid_params
    @server.expose_method("center", "ab".method(:center))

    assert_equal " ab ", call(@server, "center", [4])["result"]
    assert_equal(-32_602, error_code(@server, "center", [4, "*", "extra"]))
  end
end

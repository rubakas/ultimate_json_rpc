# frozen_string_literal: true

require "test_helper"
require "json"

class TestHandler < Minitest::Test
  def test_method_query
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Calculator)

    assert handler.method?("add")
    refute handler.method?("nonexistent")
  end

  def test_handler_size
    handler = UltimateJsonRpc::Core::Handler.new
    assert_equal 0, handler.size

    handler.expose(Calculator)
    assert_equal 2, handler.size

    handler.expose_method("ping") { "pong" }
    assert_equal 3, handler.size
  end

  def test_expose_rejects_rpc_namespace
    handler = UltimateJsonRpc::Core::Handler.new

    assert_raises(ArgumentError) { handler.expose(Calculator, namespace: "rpc") }
  end

  def test_does_not_expose_inherited_object_methods
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Greeter.new("Hi"))

    refute handler.method?("class")
    refute handler.method?("object_id")
  end

  def test_duplicate_expose_raises
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Calculator)

    assert_raises(ArgumentError) { handler.expose(Calculator) }
  end

  def test_duplicate_expose_method_raises
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose_method("foo") { "bar" }

    assert_raises(ArgumentError) { handler.expose_method("foo") { "baz" } }
  end

  def test_duplicate_across_expose_and_expose_method
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Calculator)

    assert_raises(ArgumentError) { handler.expose_method("add") { 1 } }
  end

  def test_same_method_name_different_namespace_ok
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Calculator, namespace: "a")
    handler.expose(Calculator, namespace: "b")

    assert handler.method?("a.add")
    assert handler.method?("b.add")
  end

  def test_empty_string_namespace_treated_as_no_namespace
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Calculator, namespace: "")

    assert handler.method?("add")
    refute handler.method?(".add")
  end

  def test_symbol_namespace
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Calculator, namespace: :math)

    assert handler.method?("math.add")
    assert handler.method?("math.divide")
  end

  def test_expose_target_with_no_methods
    handler = UltimateJsonRpc::Core::Handler.new
    _, err = capture_io { handler.expose(Object.new) }

    assert_equal 0, handler.size
    assert_empty handler.methods_list
    assert_match(/registered 0 methods/, err)
  end

  def test_expose_nil_raises
    handler = UltimateJsonRpc::Core::Handler.new

    assert_raises(ArgumentError) { handler.expose(nil) }
  end

  def test_methods_list_is_sorted
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose_method("zebra") { nil }
    handler.expose_method("alpha") { nil }
    handler.expose_method("middle") { nil }

    assert_equal %w[alpha middle zebra], handler.methods_list
  end

  def test_methods_info_for_required_positional_params
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Calculator)
    add_info = handler.methods_info.find { |m| m["name"] == "add" }

    assert_equal(%w[left right], add_info["params"].map { |p| p["name"] })
    assert(add_info["params"].all? { |p| p["required"] })
  end

  def test_methods_info_marks_keyword_params
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Greeter.new("Hi"))
    greet_info = handler.methods_info.find { |m| m["name"] == "greet" }

    assert_equal true, greet_info["params"][0]["keyword"]
  end

  def test_methods_info_omits_params_when_none
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose_method("ping") { "pong" }

    refute handler.methods_info[0].key?("params")
  end

  def test_methods_info_block_params_are_optional
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose_method("greet") { |name, greeting| "#{greeting}, #{name}!" }
    greet_info = handler.methods_info[0]

    assert_equal 2, greet_info["params"].size
    refute greet_info["params"][0].key?("required")
  end
end

class TestHandlerCallableMethods < Minitest::Test
  def test_expose_instance_excludes_object_methods
    target = Object.new
    target.define_singleton_method(:foo) { "foo" }

    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(target)

    assert handler.method?("foo")
    refute handler.method?("class")
    refute handler.method?("object_id")
    refute handler.method?("to_s")
    assert_equal 1, handler.size
  end
end

class TestHandlerCallableMethodsExtend < Minitest::Test
  def test_expose_module_excludes_extended_methods
    helper = Module.new { define_method(:help) { "helping" } }
    service = Module.new
    service.extend(helper)
    service.define_singleton_method(:work) { "working" }

    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(service)

    assert handler.method?("work"), "directly defined singleton method should be exposed"
    refute handler.method?("help"), "extended module method should not be auto-exposed"
  end

  def test_expose_class_excludes_extended_methods
    helper = Module.new { define_method(:help) { "helping" } }
    klass = Class.new
    klass.extend(helper)
    klass.define_singleton_method(:work) { "working" }

    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(klass)

    assert handler.method?("work"), "directly defined singleton method should be exposed"
    refute handler.method?("help"), "extended module method should not be auto-exposed"
    refute handler.method?("new"), "Class#new should not be exposed"
  end

  def test_extended_methods_can_be_exposed_explicitly
    helper = Module.new { define_method(:help) { "helping" } }
    service = Module.new
    service.extend(helper)
    service.define_singleton_method(:work) { "working" }

    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(service)
    handler.expose_method("help", service.method(:help))

    assert handler.method?("work")
    assert handler.method?("help")
  end

  def test_expose_module_excludes_comparable_methods
    service = Module.new
    service.extend(Comparable)
    service.define_singleton_method(:work) { "working" }

    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(service)

    assert handler.method?("work")
    refute handler.method?("between?")
    refute handler.method?("clamp")
  end

  def test_expose_instance_excludes_singleton_extended_methods
    helper = Module.new { define_method(:utility) { "help" } }
    obj = Object.new
    obj.extend(helper)
    obj.define_singleton_method(:work) { "done" }

    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(obj)

    assert handler.method?("work")
    refute handler.method?("utility")
  end
end

class TestHandlerMethodNameValidation < Minitest::Test
  def test_trailing_dot_rejected
    handler = UltimateJsonRpc::Core::Handler.new
    err = assert_raises(ArgumentError) { handler.expose_method("foo.") { nil } }
    assert_match(/empty segment/, err.message)
  end

  def test_leading_dot_rejected
    handler = UltimateJsonRpc::Core::Handler.new
    err = assert_raises(ArgumentError) { handler.expose_method(".foo") { nil } }
    assert_match(/empty segment/, err.message)
  end

  def test_double_dot_rejected
    handler = UltimateJsonRpc::Core::Handler.new
    err = assert_raises(ArgumentError) { handler.expose_method("a..b") { nil } }
    assert_match(/empty segment/, err.message)
  end

  def test_single_dot_rejected
    handler = UltimateJsonRpc::Core::Handler.new
    err = assert_raises(ArgumentError) { handler.expose_method(".") { nil } }
    assert_match(/empty segment/, err.message)
  end
end

class TestHandlerEdgeCases < Minitest::Test
  def test_method_not_found_exposes_method_name
    handler = UltimateJsonRpc::Core::Handler.new
    err = assert_raises(UltimateJsonRpc::Core::MethodNotFound) { handler.call("missing", nil) }

    assert_equal "missing", err.method_name
    assert_equal "Method not found: missing", err.message
  end

  def test_invoke_with_invalid_params_type_raises
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Calculator)

    assert_raises(UltimateJsonRpc::Core::InvalidParams) { handler.call("add", "not valid") }
  end

  def test_call_with_hash_params_converts_keys_to_symbols
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Greeter.new("Hi"))
    result = handler.call("greet", { "name" => "World" })

    assert_equal "Hi, World!", result
  end

  def test_call_with_nil_params
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Greeter.new("Hi"))
    result = handler.call("hello", nil)

    assert_equal "hello", result
  end
end

class TestHandlerFreeze < Minitest::Test
  def test_frozen_handler_rejects_expose
    handler = UltimateJsonRpc::Core::Handler.new
    handler.freeze

    assert_raises(FrozenError) { handler.expose(Calculator) }
  end

  def test_frozen_handler_rejects_expose_method
    handler = UltimateJsonRpc::Core::Handler.new
    handler.freeze

    assert_raises(FrozenError) { handler.expose_method("foo") { "bar" } }
  end

  def test_frozen_handler_allows_calls
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Calculator)
    handler.freeze

    assert_equal 5, handler.call("add", [2, 3])
  end

  def test_frozen_handler_allows_queries
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Calculator)
    handler.freeze

    assert handler.method?("add")
    assert_equal 2, handler.size
    refute_predicate handler, :empty?
    assert_equal %w[add divide], handler.methods_list
  end
end

class TestHandlerParamDescriptors < Minitest::Test
  def test_variadic_keyword_params
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose_method("flexible") { |**opts| opts }
    info = handler.methods_info.find { |m| m["name"] == "flexible" }

    assert_equal 1, info["params"].size
    assert_equal true, info["params"][0]["variadic"]
    assert_equal true, info["params"][0]["keyword"]
    assert_equal "opts", info["params"][0]["name"]
  end

  def test_mixed_positional_and_keyword_params
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose_method("mixed") { |a, b:, c: nil| [a, b, c] }
    info = handler.methods_info.find { |m| m["name"] == "mixed" }

    assert_equal 3, info["params"].size
    refute info["params"][0].key?("keyword")
    assert_equal true, info["params"][1]["keyword"]
    assert_equal true, info["params"][1]["required"]
    assert_equal true, info["params"][2]["keyword"]
    refute info["params"][2].key?("required")
  end

  def test_variadic_positional_params
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose_method("varargs") { |*args| args }
    info = handler.methods_info.find { |m| m["name"] == "varargs" }

    assert_equal 1, info["params"].size
    assert_equal true, info["params"][0]["variadic"]
    assert_equal "args", info["params"][0]["name"]
    refute info["params"][0].key?("keyword")
  end
end

# Ruby's own dangerous methods are never exposed; application methods that
# happen to share their names are.
class TestHandlerDangerousMethods < Minitest::Test
  DANGEROUS = %w[eval instance_eval class_eval module_eval send public_send __send__ system exec spawn fork
                 define_method remove_method undef_method binding method_missing respond_to_missing?
                 exit exit! abort require require_relative load open
                 instance_variable_get instance_variable_set class_variable_get class_variable_set
                 const_get const_set remove_const method
                 include extend prepend attr_accessor attr_reader attr_writer
                 public private protected].freeze

  DANGEROUS.each do |name|
    define_method("test_only_cannot_expose_builtin_#{name.tr("?!", "qb")}") do
      [Object.new, Module.new, Class.new].each do |target|
        handler = UltimateJsonRpc::Core::Handler.new

        assert_raises(ArgumentError) { handler.expose(target, only: [name]) }
        assert_empty handler
      end
    end
  end

  %w[send public_send __send__ instance_eval instance_variable_get instance_variable_set method extend].each do |name|
    define_method("test_public_builtin_#{name}_is_reported_as_dangerous") do
      handler = UltimateJsonRpc::Core::Handler.new
      err = assert_raises(ArgumentError) { handler.expose(Object.new, only: [name]) }

      assert_match(/'#{name}' is dangerous/, err.message)
    end
  end

  def test_discovery_refuses_builtin_dangerous_methods
    handler = UltimateJsonRpc::Core::Handler.new
    err = assert_raises(ArgumentError) { handler.expose(Kernel) }

    assert_match(/dangerous/, err.message)
  end

  def test_application_method_with_a_dangerous_name_is_discovered
    files = Module.new do
      def self.open(path) = "opened #{path}"
      def self.load(path) = "loaded #{path}"
    end
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(files)

    assert_equal %w[load open], handler.methods_list
    assert_equal "opened a.txt", handler.call("open", ["a.txt"])
  end

  # Discovery skips anything that overrides a method every Object has (to_s,
  # inspect, send, ...), so such a method has to be named.
  def test_application_override_of_an_object_method_is_exposed_when_named
    mailer = Class.new { def send(message) = "sent #{message}" }
    handler = UltimateJsonRpc::Core::Handler.new
    capture_io { handler.expose(mailer.new) }

    assert_empty handler

    handler.expose(mailer.new, only: [:send])

    assert_equal "sent hi", handler.call("send", ["hi"])
  end

  def test_application_method_with_a_dangerous_name_can_be_named_in_only
    target = Object.new
    target.define_singleton_method(:eval) { |expression| "evaluated #{expression}" }
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(target, only: [:eval])

    assert_equal "evaluated 1", handler.call("eval", ["1"])
  end

  DANGEROUS.each do |name|
    define_method("test_expose_method_accepts_the_name_#{name.tr("?!", "qb")}") do
      handler = UltimateJsonRpc::Core::Handler.new
      handler.expose_method("files.#{name}") { "ok" }
      handler.expose_method(name) { "ok" }

      assert_equal "ok", handler.call(name, nil)
      assert_equal "ok", handler.call("files.#{name}", nil)
    end
  end

  def test_dangerous_word_is_allowed_as_a_namespace
    health = Module.new { def self.status = "up" }
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(health, namespace: "system")

    assert_equal "up", handler.call("system.status", nil)
  end

  def test_rpc_prefix_stays_reserved
    handler = UltimateJsonRpc::Core::Handler.new

    assert_raises(ArgumentError) { handler.expose_method("rpc.custom") { nil } }
  end
end

# Which methods expose finds by itself, and which it finds when they are named.
class TestHandlerExposeLookup < Minitest::Test
  module Polite
    def greet = "hello"
  end

  class Base
    def from_base = "from base"
  end

  class Service < Base
    include Polite

    def own = "own"

    private

    def secret = "secret"
  end

  module SelfExtended
    extend self

    def hi = "hi"

    private

    def hidden = "hidden"
  end

  def setup
    @handler = UltimateJsonRpc::Core::Handler.new
  end

  def test_discovery_finds_only_the_methods_the_class_defines
    @handler.expose(Service.new)

    assert_equal %w[own], @handler.methods_list
  end

  def test_only_finds_inherited_and_mixed_in_methods
    @handler.expose(Service.new, only: %i[from_base greet own])

    assert_equal %w[from_base greet own], @handler.methods_list
    assert_equal "from base", @handler.call("from_base", nil)
    assert_equal "hello", @handler.call("greet", nil)
  end

  def test_only_finds_methods_from_an_extended_module
    service = Module.new
    service.extend(Polite)
    @handler.expose(service, only: [:greet])

    assert_equal "hello", @handler.call("greet", nil)
  end

  def test_only_rejects_a_name_the_target_does_not_have
    err = assert_raises(ArgumentError) { @handler.expose(Service.new, only: %i[own missing]) }

    assert_match(/has no public method 'missing'/, err.message)
    assert_empty @handler
  end

  def test_only_rejects_a_private_method
    err = assert_raises(ArgumentError) { @handler.expose(Service.new, only: [:secret]) }

    assert_match(/has no public method 'secret'/, err.message)
  end

  def test_discovery_finds_methods_of_a_module_that_extends_itself
    @handler.expose(SelfExtended)

    assert_equal %w[hi], @handler.methods_list
    assert_equal "hi", @handler.call("hi", nil)
  end

  def test_except_applies_to_a_module_that_extends_itself
    _, err = capture_io { @handler.expose(SelfExtended, except: [:hi]) }

    assert_empty @handler
    assert_match(/registered 0 methods/, err)
  end
end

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

# expose registers what the call says. No method name is special.
class TestHandlerNoSpecialNames < Minitest::Test
  NAMES = %w[eval send system open load method public freeze to_s inspect].freeze

  NAMES.each do |name|
    define_method("test_expose_method_accepts_the_name_#{name}") do
      handler = UltimateJsonRpc::Core::Handler.new
      handler.expose_method(name) { "ok" }
      handler.expose_method("files.#{name}") { "ok" }

      assert_equal "ok", handler.call(name, nil)
      assert_equal "ok", handler.call("files.#{name}", nil)
    end

    define_method("test_#{name}_is_allowed_as_a_namespace") do
      health = Module.new { def self.status = "up" }
      handler = UltimateJsonRpc::Core::Handler.new
      handler.expose(health, namespace: name)

      assert_equal "up", handler.call("#{name}.status", nil)
    end
  end

  def test_discovery_registers_every_public_method_the_module_defines
    files = Module.new do
      def self.open(path) = "opened #{path}"
      def self.load(path) = "loaded #{path}"
      def self.freeze = "frozen"
    end
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(files)

    assert_equal %w[freeze load open], handler.methods_list
    assert_equal "opened a.txt", handler.call("open", ["a.txt"])
  end

  def test_discovery_registers_every_public_method_the_class_defines
    mailer = Class.new do
      def send(message) = "sent #{message}"
      def to_s = "mailer"
      def deliver = "delivered"
    end
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(mailer.new)

    assert_equal %w[deliver send to_s], handler.methods_list
    assert_equal "sent hi", handler.call("send", ["hi"])
  end

  def test_except_removes_a_discovered_method
    report = Class.new do
      def run = "ran"
      def to_s = "report"
    end
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(report.new, except: [:to_s])

    assert_equal %w[run], handler.methods_list
  end

  def test_only_registers_exactly_what_is_named_even_a_ruby_method
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose("abc", only: %i[upcase length])

    assert_equal %w[length upcase], handler.methods_list
    assert_equal "ABC", handler.call("upcase", nil)
  end

  # The README says so in as many words; keep it true.
  def test_exposing_kernel_registers_system_eval_and_exec
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Kernel)

    assert handler.method?("system")
    assert handler.method?("eval")
    assert handler.method?("exec")
  end

  def test_only_registers_instance_eval_when_named
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(Object.new, only: [:instance_eval])

    assert_equal %w[instance_eval], handler.methods_list
  end

  def test_rpc_prefix_stays_reserved
    handler = UltimateJsonRpc::Core::Handler.new

    assert_raises(ArgumentError) { handler.expose_method("rpc.custom") { nil } }
  end
end

# A bare Object.new is a holder for singleton methods; Object is not its own
# class, so whatever else has been defined on Object is not part of the target.
class TestHandlerBareObject < Minitest::Test
  def test_only_the_methods_defined_on_the_object_are_discovered
    Object.class_eval { def __ujr_added_to_every_object = "everywhere" }
    target = Object.new
    target.define_singleton_method(:ping) { "pong" }
    handler = UltimateJsonRpc::Core::Handler.new
    handler.expose(target)

    assert_equal %w[ping], handler.methods_list
  ensure
    Object.send(:remove_method, :__ujr_added_to_every_object)
  end

  def test_bare_object_without_methods_registers_nothing
    handler = UltimateJsonRpc::Core::Handler.new
    capture_io { handler.expose(Object.new) }

    assert_empty handler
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

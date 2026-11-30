# frozen_string_literal: true

# Runs every ```ruby block of a Markdown file and reports the ones that fail.
# Used by test/test_readme.rb, in a subprocess, so that the constants the
# document defines (Calculator, MyTest, ...) do not leak into the test suite.
#
# Usage: ruby -Ilib test/support/readme_runner.rb README.md
#
# A block is skipped when the line before its opening fence is
#   <!-- readme-test: skip (reason) -->
# Each block runs with a fresh `server` and the stand-ins defined in World.

require "json"
require "logger"
require "stringio"
require "minitest"
require "ultimate_json_rpc"

module ReadmeRunner
  Block = Struct.new(:line, :code, :skip)
  SKIP = /<!--\s*readme-test:\s*skip\b/
  ADD_REQUEST = '{"jsonrpc":"2.0","method":"add","params":[2,3],"id":1}'

  # A JSON-RPC request that also answers the questions a web request would.
  class SampleRequest < String
    def ip = "127.0.0.1"
  end

  # Stand-in for the framework the logging example mentions.
  module Rails
    def self.logger = Logger.new(IO::NULL)
  end

  # Stand-ins for what the document refers to without defining.
  class World
    def server = @server ||= UltimateJsonRpc::Server.new(name: "My API", version: "1.0")
    def request = SampleRequest.new(ADD_REQUEST)
    def some_instance = Struct.new(:greeting) { def hello = greeting }.new("hi")
    def current_user = "alice"
    def json_requests = [ADD_REQUEST]
    def run(app) = app

    alias json request
    alias raw_json request
    alias request_json request

    # Running the document's own code is the point of this file.
    def evaluate(block, path) = binding.eval(block.code, path, block.line) # rubocop:disable Security/Eval
  end

  module_function

  def blocks(markdown)
    found = []
    lines = markdown.lines
    lines.each_with_index do |line, index|
      next unless line.start_with?("```ruby")

      length = lines[(index + 1)..].index { |l| l.start_with?("```") }
      found << Block.new(index + 2, lines[index + 1, length].join, index.positive? && lines[index - 1].match?(SKIP))
    end
    found
  end

  # Returns [failure messages, one-line summary of what ran].
  def run(path)
    known_tests = Minitest::Test.subclasses
    runnable, skipped = blocks(File.read(path)).partition { |block| !block.skip }
    failed = runnable.filter_map { |block| block_failure(block, path) }
    tests = (Minitest::Test.subclasses - known_tests).flat_map { |test_class| test_methods(test_class) }
    failed += tests.filter_map { |test_class, name| test_failure(test_class, name) }
    [failed, "#{runnable.size} blocks run, #{skipped.size} skipped, #{tests.size} tests run"]
  end

  def block_failure(block, path)
    World.new.evaluate(block, path)
    nil
  rescue ScriptError, StandardError => e
    "#{path}:#{block.line}: #{e.class}: #{e.message.lines.first.chomp}"
  end

  def test_methods(test_class)
    test_class.public_instance_methods.grep(/\Atest_/).sort.map { |name| [test_class, name] }
  end

  def test_failure(test_class, name)
    result = test_class.new(name).run
    "#{test_class}##{name}: #{result.failures.first.message.lines.first.chomp}" unless result.passed?
  end
end

if $PROGRAM_NAME == __FILE__
  failures, summary = ReadmeRunner.run(ARGV.fetch(0))
  puts failures, summary
  exit failures.empty? ? 0 : 1
end

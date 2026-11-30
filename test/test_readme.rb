# frozen_string_literal: true

require "test_helper"
require "English"
require "support/subprocess_helper"

# The README is executed, so it cannot drift from the code.
class TestReadme < Minitest::Test
  include SubprocessHelper

  README = File.join(ROOT, "README.md")
  RUNNER = File.join(ROOT, "test/support/readme_runner.rb")

  def test_every_ruby_block_runs
    output, success = run_ruby(RUNNER, README)

    assert success, "README code blocks failed:\n#{output}"
    blocks, tests = output.match(/(\d+) blocks run, \d+ skipped, (\d+) tests run/)&.captures&.map(&:to_i)

    assert_operator blocks.to_i, :>=, 30, "expected the README's code blocks to run, got: #{output}"
    assert_operator tests.to_i, :>=, 4, "expected the README's test class to run, got: #{output}"
  end

  def test_every_constant_mentioned_exists
    Dir[File.join(LIB, "ultimate_json_rpc/{extras,transport}/*.rb")].each { |file| require file }
    names = File.read(README).scan(/\bUltimateJsonRpc(?:::[A-Z]\w*)+/).uniq
    missing = names.reject { |name| Object.const_defined?(name) }

    refute_empty names
    assert_empty missing, "README mentions constants that do not exist"
  end

  def test_changelog_and_prd_know_the_current_version
    version = UltimateJsonRpc::VERSION

    assert_includes File.read(File.join(ROOT, "CHANGELOG.md")), "## [#{version}]"
    assert_includes File.read(File.join(ROOT, "PRD.md")), "Current version: #{version}"
  end

  def test_every_required_file_exists
    paths = File.read(README).scan(%r{require "(ultimate_json_rpc[\w/]*)"}).flatten.uniq
    missing = paths.reject { |path| File.exist?(File.join(LIB, "#{path}.rb")) }

    refute_empty paths
    assert_empty missing, "README requires files that do not exist"
  end
end

# frozen_string_literal: true

require "rbconfig"
require "tmpdir"

# Runs Ruby scripts the way a user would, outside the test process.
module SubprocessHelper
  ROOT = File.expand_path("../..", __dir__)
  LIB = File.join(ROOT, "lib")

  private

  # Returns [combined stdout and stderr, success?]. The script gets +stdin+
  # and then end-of-file, and is killed if it outlives +timeout+ seconds.
  def run_ruby(*args, stdin: "", timeout: 30)
    Dir.mktmpdir do |dir|
      IO.popen([RbConfig.ruby, "-I#{LIB}", *args], "r+", chdir: dir, err: %i[child out]) do |io|
        io.write(stdin)
        io.close_write
        reader = Thread.new { io.read }
        unless reader.join(timeout)
          Process.kill("KILL", io.pid)
          flunk "#{args.join(" ")} did not finish within #{timeout}s"
        end
        @output = reader.value
      end
    end
    [@output, $CHILD_STATUS.success?]
  end
end

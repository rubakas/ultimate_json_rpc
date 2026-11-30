# frozen_string_literal: true

module DiscoverHelper
  private

  # The document as a client would receive it. Read from the server directly:
  # what rpc.discover returns over the wire is covered in test/test_discover.rb.
  def discover_result(server)
    JSON.parse(JSON.generate(server.openrpc_document))
  end

  def discover_methods(server)
    discover_result(server)["methods"]
  end
end

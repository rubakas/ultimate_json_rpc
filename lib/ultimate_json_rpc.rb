# frozen_string_literal: true

require "json"
require_relative "ultimate_json_rpc/version"

module UltimateJsonRpc
  module Core
    class Error < StandardError; end
  end

  CURRENT_REQUEST_KEY = :ultimate_json_rpc_current_request
  private_constant :CURRENT_REQUEST_KEY

  # The request being dispatched on the current fiber, or nil outside a
  # dispatch. This is how an exposed method reaches the request context:
  #
  #   def self.whoami = UltimateJsonRpc.current_request.context[:user]
  #
  # Set while the middleware chain and the method run. Fibers and threads
  # started from there see the same request.
  def self.current_request = Fiber[CURRENT_REQUEST_KEY]
end

require_relative "ultimate_json_rpc/core/errors"
require_relative "ultimate_json_rpc/core/request"
require_relative "ultimate_json_rpc/core/response"
require_relative "ultimate_json_rpc/core/handler"
require_relative "ultimate_json_rpc/server"

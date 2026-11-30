# UltimateJsonRpc

[![CI](https://github.com/rubakas/ultimate_json_rpc/actions/workflows/main.yml/badge.svg)](https://github.com/rubakas/ultimate_json_rpc/actions/workflows/main.yml)
[![Gem Version](https://img.shields.io/gem/v/ultimate_json_rpc.svg)](https://rubygems.org/gems/ultimate_json_rpc)
[![Downloads](https://img.shields.io/gem/dt/ultimate_json_rpc.svg)](https://rubygems.org/gems/ultimate_json_rpc)
[![Ruby](https://img.shields.io/badge/ruby-%3E%3D%203.2-ruby.svg)](https://www.ruby-lang.org)
[![License](https://img.shields.io/badge/license-MIT-blue.svg)](https://opensource.org/licenses/MIT)
[![JSON-RPC 2.0](https://img.shields.io/badge/JSON--RPC-2.0-orange.svg)](https://www.jsonrpc.org/specification)

Network-agnostic JSON-RPC 2.0 server that exposes Ruby modules, classes, and instances as callable RPC endpoints. UltimateJsonRpc handles JSON-RPC message parsing, method dispatch, and response serialization — transport (HTTP, WebSocket, stdio, TCP, etc.) is the caller's responsibility.

> [!WARNING]
> **Every method you register can be called by anyone who can reach the server, with any arguments.**
> UltimateJsonRpc registers exactly what you tell it to and nothing else. It has no list of forbidden methods, skips nothing because of its name, adds no authentication, puts nothing into the request context on its own, and does not describe its methods to clients unless you register that too. `server.expose(obj)` publishes every public method defined on `obj`. Read [Which methods get exposed](#which-methods-get-exposed) before you expose anything.

## Installation

Add to your Gemfile:

<!-- readme-test: skip (a Gemfile line, not code to run) -->
```ruby
gem "ultimate_json_rpc"
```

## Usage

```ruby
require "ultimate_json_rpc"

# Define your service
module Calculator
  def self.add(a, b) = a + b
  def self.divide(a, b) = a.to_f / b
end

# Create a server and expose objects
server = UltimateJsonRpc::Server.new(name: "My API", version: "1.0")
server.expose(Calculator, descriptions: { add: "Add two numbers" })
server.expose(some_instance, namespace: "greeter")

# Handle a JSON-RPC request string, get a JSON-RPC response string
request = '{"jsonrpc":"2.0","method":"add","params":[2,3],"id":1}'
response = server.handle(request)
# => '{"jsonrpc":"2.0","result":5,"id":1}'
```

### Expose individual methods

```ruby
server.expose_method("double", description: "Double a number") { |n| n * 2 }
server.expose_method("greet") { |name:, greeting: "Hello"| "#{greeting}, #{name}!" }
```

### Which methods get exposed

**Exactly the ones you register. UltimateJsonRpc never adds to that list, never removes from it, and never refuses a name.**

These are all the rules there are:

| You write | What gets registered |
|---|---|
| `server.expose(target)` | Every public method defined directly on `target`. For a module or class: its own singleton methods (`def self.add`), plus its instance methods if it does `extend self`. For an instance: the public methods written in its class, and those defined on the object itself. |
| `server.expose(target, only: [...])` | Exactly the named public methods, wherever they are defined, inherited ones included. A name `target` has no public method for raises `ArgumentError`. |
| `server.expose(target, except: [...])` | What `server.expose(target)` would register, minus the named ones. |
| `server.expose_method(name) { ... }` | That one block or callable, under that name. |

`expose(target)` leaves out inherited and mixed-in methods, and a bare `Object.new` contributes only the methods defined on that object. Nothing else is left out.

What follows from these rules is your responsibility, not the gem's:

- **Anyone who can reach the server can call every registered method, with any JSON arguments, as often as they like.** There is no authentication, authorization or rate limiting unless you add it ([Authorization](#authorization), [Rate limiting](#rate-limiting)).
- **There is no list of forbidden methods.** `server.expose(Kernel)` registers `system`, `eval` and `exec`. `only: [:instance_eval]` registers `instance_eval`. Versions before 2.0 refused these; 2.0 does what the call says.
- **No method is skipped because of what it is called.** If your class defines a public `to_s`, `inspect` or `send`, `server.expose(obj)` registers it.
- **`expose(target)` takes the method list as it is when it runs.** A public method someone adds to an exposed class later is published at the next boot, and nobody is asked. Use `only:` to make the list part of your code.
- **The server does not describe itself to clients.** `rpc.discover` is "Method not found" until you call `server.expose_discovery`; after that it lists every registered method to anyone who asks ([Service discovery](#service-discovery)).

State the list, look at it, and lock it:

```ruby
module Admin
  def self.status = "ok"
  def self.wipe_everything = "gone"    # public, so server.expose(Admin) would publish it
end

server.expose(Admin, only: [:status])  # the list is now part of your code
server.methods_list                    # => ["status"]
server.freeze                          # nothing more can be registered
```

A test such as `assert_equal %w[status], server.methods_list` keeps it that way.

### Chainable API

All setup methods return `self`, and the server is callable via `to_proc`:

```ruby
server = UltimateJsonRpc::Server.new
  .expose(Calculator, namespace: "calc")
  .expose_method("ping") { "pong" }
  .use { |req, next_call| next_call.call }

# Use to_proc for mapping over requests
responses = json_requests.map(&server)
```

### Return type annotations

Declare return types for discovery metadata (purely informational, no runtime enforcement):

```ruby
server.expose_method("sum", returns: { "type" => "number" }) { |a, b| a + b }
server.expose(Calculator, returns: { add: { "type" => "number" } })
```

### Service discovery

The server can describe its methods as an [OpenRPC](https://open-rpc.org/) 1.3.2-compatible document. Your own code can always read it:

```ruby
server.openrpc_document
# => {"openrpc"=>"1.3.2", "info"=>{"title"=>"My API", "version"=>"1.0"}, "methods"=>[...]}
```

**Clients cannot, unless you say so.** `rpc.discover` is not answered until you register it:

```ruby
server.expose_discovery

request = '{"jsonrpc":"2.0","method":"rpc.discover","id":1}'
server.handle(request)
# => '{"jsonrpc":"2.0","result":{"openrpc":"1.3.2","info":{"title":"My API","version":"1.0"},"methods":[...]},"id":1}'
```

Once registered, it tells any client the name, parameters and description of every method. To limit who may ask, use `server.authorize("rpc.discover") { |request| ... }`.

### Middleware

Add cross-cutting concerns like logging, auth, or rate limiting:

```ruby
server.use do |request, next_call|
  puts "Calling #{request.method_name}"
  result = next_call.call
  puts "Done"
  result
end

# Reject unauthorized calls
server.use do |request, next_call|
  raise UltimateJsonRpc::ApplicationError.new(code: 403, message: "Forbidden") unless authorized?(request)

  next_call.call
end
```

Middleware runs in registration order (first registered = outermost wrapper).

#### Scoped middleware

Target specific methods or namespaces with `only:` / `except:`, supporting glob patterns:

```ruby
# Only run for admin namespace methods
server.use(only: ["admin.*"]) do |request, next_call|
  raise UltimateJsonRpc::ApplicationError.new(code: 403, message: "Forbidden") unless admin?(request)
  next_call.call
end

# Run for everything except health checks
server.use(except: ["ping", "health"]) do |request, next_call|
  log(request)
  next_call.call
end
```

### Request context

`request.context` is a per-request Hash for everything that is not part of the JSON-RPC message: who is calling, over which connection, with which credentials.

**It is empty unless you fill it.** No adapter adds anything by itself: not the Rack env, not a header, not the caller's address. To fill it, pass `context:` to `handle` (or `handle_parsed`); every request, including each item of a batch, gets its own copy:

```ruby
server.handle(json, context: { user: current_user, ip: request.ip })
```

With the Rack and WebSocket adapters, the context is whatever your `context:` callable returns, and empty if you gave none (see [Transport examples](#transport-examples)).

Middleware reads the context and can add to it:

```ruby
server.use do |request, next_call|
  request.context[:user] = authenticate(request.context[:token])
  next_call.call
end
```

Exposed methods reach it through `UltimateJsonRpc.current_request`, which is set while the middleware chain and the method run and is `nil` otherwise:

```ruby
module Account
  def self.whoami = UltimateJsonRpc.current_request.context[:user].name
end
```

`current_request` is fiber-local and is inherited by fibers and threads started from inside the method, so it is safe with concurrent batches and threaded servers.

### Instrumentation hooks

Read-only lifecycle hooks for observability — they can't alter responses or swallow errors:

```ruby
server.on(:request)  { |request| puts "→ #{request.method_name}" }
server.on(:response) { |request, result, duration| puts "← #{request.method_name} (#{duration}s)" }
server.on(:error)    { |request, error, duration| log_error(error, method: request.method_name) }
```

Hook errors are rescued and logged via `Kernel.warn`, never breaking dispatch.

### Custom JSON serializer

Swap the JSON encoder/decoder (defaults to stdlib `JSON`):

<!-- readme-test: skip (needs the oj gem) -->
```ruby
require "oj"
Oj.mimic_JSON
server = UltimateJsonRpc::Server.new(json: Oj)
```

Any object responding to `parse(string)` and `generate(object)` works.

### Concurrent batches

Opt-in parallel processing for batch requests:

```ruby
server = UltimateJsonRpc::Server.new(concurrent_batches: true)
# Batch items are processed in parallel using threads
# Respects max_batch_size and request timeout
```

### Request timeout

Set a per-server timeout (in seconds) to prevent slow handlers from blocking:

```ruby
server = UltimateJsonRpc::Server.new(timeout: 5)
# Handlers exceeding 5 seconds receive a -32001 "Request timeout" error
```

### Parameter validation

Declare parameter schemas to validate incoming params before dispatch:

```ruby
server.expose_method("sum", params_schema: {
  a: { "type" => "number" },
  b: { "type" => "number" }
}) { |a, b| a + b }

server.expose(Calculator, params_schema: {
  add: { a: { "type" => "number" }, b: { "type" => "number" } }
})
```

Supported JSON Schema keywords: `type` (`string`, `number`, `integer`, `boolean`, `array`, `object`, `null`) and `enum`. On mismatch, returns `-32602 Invalid params` with a descriptive message. Schemas also appear in the OpenRPC document.

### Method deprecation

Mark methods as deprecated in discovery metadata (purely informational, no runtime enforcement):

```ruby
server.expose_method("old_add", deprecated: true) { |a, b| a + b }
server.expose_method("old_multiply", deprecated: "Use multiply_v2 instead") { |a, b| a * b }
server.expose(Calculator, deprecated: { add: "Use add_v2" })
```

Deprecated methods still work normally but appear flagged in the OpenRPC document.

### Per-method profiling

Collect per-method timing statistics:

```ruby
require "ultimate_json_rpc/extras/profiler"

profiler = UltimateJsonRpc::Extras::Profiler.new(server)
# ... handle requests ...
profiler["add"]  # => {count: 150, min: 0.0001, max: 0.05, avg: 0.002, p50: ..., p95: ..., p99: ...}
profiler.stats   # => all methods
profiler.reset   # clear data
```

### Structured logging

Logger-agnostic observability:

```ruby
require "ultimate_json_rpc/extras/logging"

UltimateJsonRpc::Extras::Logging.new(server, Logger.new($stdout))           # logs at INFO by default
UltimateJsonRpc::Extras::Logging.new(server, Rails.logger, level: :debug)   # custom level
```

Successful responses log at the specified level; errors always log at ERROR.

### Rate limiting

Sliding-window rate limiting with per-caller keying:

```ruby
require "ultimate_json_rpc/extras/rate_limit"

UltimateJsonRpc::Extras::RateLimiter.new(server, max: 100, period: 60)                        # 100 req/min global
UltimateJsonRpc::Extras::RateLimiter.new(server, max: 10, period: 60, only: ["expensive.*"])  # per-method
UltimateJsonRpc::Extras::RateLimiter.new(server, max: 50, period: 60, key: :api_key)         # per-caller via context
```

### Authorization

Declarative access control with glob patterns:

```ruby
server.authorize("admin.*") { |req| req.context[:role] == :admin }
server.authorize("users.delete", code: 1001, message: "Insufficient permissions") do |req|
  req.context[:permissions]&.include?("delete")
end
```

Returns `ApplicationError` (code 403 by default) when the block returns falsy.

### Error catalog

Register application-specific error codes for discovery:

```ruby
server.register_error(code: 42, message: "InsufficientFunds", description: "Account balance too low")
server.register_error(code: 43, message: "AccountLocked")
```

Registered errors appear in the OpenRPC document under `components.errors`, so consumers know which error codes to expect.

### Error handling

Raise `ApplicationError` for custom error codes, or `ServerError` for implementation-defined errors:

```ruby
server.expose_method("withdraw") do |amount|
  raise UltimateJsonRpc::ApplicationError.new(code: 42, message: "Insufficient funds", data: { "balance" => 10 }) if amount > 10

  "ok"
end

server.expose_method("status") do
  raise UltimateJsonRpc::ServerError.new(code: -32_050, message: "Server shutting down")
end
```

Params are checked against the method's signature before it is called: a wrong number of positional arguments, a missing required keyword, or an unknown keyword returns Invalid params (`-32602`) without running the method. Every exception raised inside the method, including `ArgumentError`, becomes Internal error (`-32603`).

A block passed to `expose_method` keeps Ruby's block semantics: extra positional arguments are ignored and missing ones are `nil`. Pass a lambda (`->(a, b) { ... }`) when you want the argument count enforced.

### Error visibility

By default, internal error details (exception messages) are hidden from clients:

```ruby
server = UltimateJsonRpc::Server.new                    # expose_errors: false (default)
# Internal errors return generic "Internal server error" in the data field

server = UltimateJsonRpc::Server.new(expose_errors: true)
# Internal errors include the actual exception message in the data field
```

`ApplicationError`, `ServerError`, and `MethodNotFound` always expose their details regardless of this setting, since those are intentionally raised by your code.

Protocol-level errors (`InvalidRequest`, `InvalidParams`, and unhandled exceptions) are gated by `expose_errors`. `InvalidParams` is a protocol-level check (signature mismatch, schema type mismatch, enum violation) — for application-level business validation, raise `ApplicationError` instead.

### Freezing

Lock the server after setup to prevent accidental modifications:

```ruby
server.freeze  # expose, expose_method, use will now raise FrozenError
server.handle(request)  # still works
```

### Features

- **JSON-RPC 2.0** compliant (requests, notifications, batch requests)
- **Expose modules** — singleton methods become RPC methods, including modules that `extend self`
- **Expose instances** — public methods become RPC methods
- **Expose blocks** — `server.expose_method("name") { ... }` for standalone methods
- **Namespacing** — `server.expose(obj, namespace: "ns")` makes methods callable as `ns.method_name`
- **Method filtering** — `server.expose(obj, only: [:add])` or `except: [:internal]`; `only:` also reaches inherited methods
- **Method descriptions** — `descriptions:` hash or `description:` keyword for discovery
- **Return type annotations** — `returns:` hash or keyword for discovery metadata
- **Service metadata** — `name:` and `version:` appear in the OpenRPC document
- **Positional and keyword params** — arrays map to positional args, objects map to keyword args
- **Service discovery** — `server.openrpc_document` for you; `rpc.discover` for clients once you call `expose_discovery`
- **Middleware** — `server.use { |request, next_call| ... }` for cross-cutting concerns
- **Request context** — transports seed `request.context`; methods read it via `UltimateJsonRpc.current_request`
- **Scoped middleware** — `only:` / `except:` with glob patterns to target specific methods or namespaces
- **Instrumentation hooks** — `on(:request)`, `on(:response)`, `on(:error)` for read-only observability
- **Parameter validation** — `params_schema:` with JSON Schema types and enum constraints
- **Request timeout** — `Server.new(timeout: 5)` prevents slow handlers from blocking
- **Method deprecation** — mark methods as deprecated in discovery metadata
- **Error catalog** — `register_error` documents app error codes in the OpenRPC document
- **Authorization** — `authorize("admin.*") { |req| ... }` for declarative access control
- **Error handling** — standard JSON-RPC error codes, `ApplicationError`, and `ServerError`
- **Error visibility** — `expose_errors: true` to include exception messages in error responses
- **Rate limiting** — sliding-window `Extras::RateLimiter.new(server, max:, period:)` with per-caller keying
- **Explicit surface** — a client can only call what you registered; `methods_list` shows it
- **Chainable API** — all setup methods return `self`
- **Callable** — `to_proc` enables `requests.map(&server)`
- **Rack adapter** — `UltimateJsonRpc::Transport::Rack.new(server)` for instant HTTP deployment
- **MCP adapter** — `UltimateJsonRpc::Extras::MCP.new(server).run` for AI tool integration (Claude, Cursor, etc.)
- **stdio adapter** — `UltimateJsonRpc::Transport::Stdio.new(server).run` for CLI/MCP-style integrations
- **Test helpers** — `rpc_call`, `assert_rpc_success`, `assert_rpc_error` for cleaner tests
- **Concurrent batches** — `concurrent_batches: true` processes batch items in parallel
- **Custom JSON** — `json: Oj` to swap the JSON encoder/decoder
- **Batch size limit** — `max_batch_size: 100` (default) prevents oversized batch requests
- **Freezable** — `server.freeze` locks configuration after setup

### Transport examples

UltimateJsonRpc is transport-agnostic. Here are common setups:

#### Rack (HTTP)

Use the built-in Rack adapter:

```ruby
# config.ru
require "ultimate_json_rpc"
require "ultimate_json_rpc/transport/rack"

server = UltimateJsonRpc::Server.new(name: "My API")
server.expose(Calculator)

run UltimateJsonRpc::Transport::Rack.new(server)
```

`UltimateJsonRpc::Transport::Rack` handles Content-Type, returns 200 for responses, 204 for notifications, and 405 for non-POST requests.

Nothing from the HTTP request reaches `request.context` unless you say so. Pass `context:`, a callable that receives the Rack env and returns exactly what middleware, `authorize` blocks and your methods should see:

```ruby
run UltimateJsonRpc::Transport::Rack.new(server, context: ->(env) { { token: env["HTTP_AUTHORIZATION"] } })
```

#### MCP (Model Context Protocol)

Expose methods as AI tools via MCP:

```ruby
require "ultimate_json_rpc/extras/mcp"

server = UltimateJsonRpc::Server.new(name: "My Tools", version: "1.0")
server.expose(Calculator, descriptions: { add: "Add two numbers" })

UltimateJsonRpc::Extras::MCP.new(server).run
```

`UltimateJsonRpc::Extras::MCP` handles the MCP lifecycle (`initialize`, `tools/list`, `tools/call`), maps methods to tool definitions with input schemas, and runs over stdio for integration with Claude, Cursor, and other AI tools.

#### WebSocket

Use the WebSocket adapter with any Rack-compatible library (e.g., `faye-websocket`):

<!-- readme-test: skip (needs faye-websocket and a live connection) -->
```ruby
require "ultimate_json_rpc/transport/websocket"

ws_handler = UltimateJsonRpc::Transport::WebSocket.new(server)

# In your Rack app:
ws = Faye::WebSocket.new(env)
ws_handler.call(env, ws)
```

As with Rack, nothing from the handshake reaches `request.context` unless you pass `WebSocket.new(server, context: ->(env) { ... })`; what it returns is used for every message on that socket.

See `examples/websocket_server.ru` for a complete runnable example.

#### TCP

Use the built-in TCP adapter for internal microservices:

<!-- readme-test: skip (starts a server that runs until interrupted) -->
```ruby
require "ultimate_json_rpc/transport/tcp"

server = UltimateJsonRpc::Server.new
server.expose(Calculator)

UltimateJsonRpc::Transport::TCP.new(server, port: 4000).run
```

`UltimateJsonRpc::Transport::TCP` accepts newline-delimited JSON-RPC over TCP, handles multiple concurrent clients via threads, and supports `SIGINT`/`SIGTERM` for graceful shutdown.

#### stdio

Use the built-in stdio adapter:

```ruby
require "ultimate_json_rpc"
require "ultimate_json_rpc/transport/stdio"

server = UltimateJsonRpc::Server.new
server.expose(Calculator)

UltimateJsonRpc::Transport::Stdio.new(server).run
```

`UltimateJsonRpc::Transport::Stdio` reads newline-delimited JSON-RPC from stdin, writes responses to stdout, skips empty lines, and handles `SIGINT`/`SIGTERM` for graceful shutdown.

### Pre-parsed input

If you've already parsed the JSON (e.g. from a WebSocket frame), use `handle_parsed` to skip the parse step:

```ruby
data = JSON.parse(raw_json)
response = server.handle_parsed(data)
```

### Request/response recording

Capture exchanges for replay and regression testing:

```ruby
require "ultimate_json_rpc/extras/recorder"

recorder = UltimateJsonRpc::Extras::Recorder.new(server)
server.handle(request_json)
recorder.exchanges  # => [{"method" => "add", "params" => [2, 3], "result" => 5, "duration" => 0.001}]

# Write JSONL to a file
recorder = UltimateJsonRpc::Extras::Recorder.new(server, output: File.open("exchanges.jsonl", "a"))
```

### Test helpers

UltimateJsonRpc ships with optional test helpers for cleaner assertions:

```ruby
require "ultimate_json_rpc/extras/test_helpers"

class MyTest < Minitest::Test
  include UltimateJsonRpc::Extras::TestHelpers

  def setup
    @server = UltimateJsonRpc::Server.new.expose(Calculator)
  end

  def test_addition
    response = rpc_call(@server, "add", params: [2, 3])
    assert_rpc_success response, expected: 5
  end

  def test_method_not_found
    response = rpc_call(@server, "nonexistent")
    assert_rpc_error response, code: -32_601
  end

  def test_notification
    assert_rpc_notification @server, "add", params: [1, 2]
  end

  def test_caller_identity
    @server.expose_method("whoami") { UltimateJsonRpc.current_request.context[:user] }
    response = rpc_call(@server, "whoami", context: { user: "alice" })
    assert_rpc_success response, expected: "alice"
  end
end
```

## Upgrading from 1.x to 2.0

2.0 removes everything the gem used to decide on your behalf. Before deploying it, print `server.methods_list` under 1.x and under 2.0 and compare the two.

| 1.x | 2.0 | What to do |
|---|---|---|
| `expose` raised "method name '...' is dangerous" for 41 names (`open`, `load`, `send`, `system`, ...), also as namespaces and in `expose_method`. | No name is refused. | If you counted on that error to stop something being published, list the methods with `only:`. |
| `expose(obj)` skipped a method your class defined when every object has one of that name (`to_s`, `inspect`, `send`, `hash`, `==`). | It is registered like any other public method. | Remove it with `except:`, or use `only:`. |
| `only:` ignored a name the target did not have. | `only:` raises `ArgumentError` for it, and finds inherited methods. | Fix the name. |
| (1.1 only) The Rack and WebSocket adapters put `{ rack_env: env }` into `request.context`. | The context is empty unless you pass `context:`. | `Transport::Rack.new(server, context: ->(env) { { token: env["HTTP_AUTHORIZATION"] } })` |
| `rpc.discover` was always answered. | It is "Method not found" until you register it. | `server.expose_discovery`, if clients need it. `server.openrpc_document` and `Extras::Docs` work without it. |
| "Method not found" carried `data: "Internal server error"`. | It carries `data: "Method not found: <name>"`. | Nothing, unless a client matched on the old text. |

## Development

```bash
bin/setup       # Install dependencies
rake test       # Run tests
rake rubocop    # Run linter
rake            # Run both
bin/console     # Interactive console
```

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/rubakas/ultimate_json_rpc.

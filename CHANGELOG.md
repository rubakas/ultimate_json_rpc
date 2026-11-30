# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [2.0.1] - 2026-11-30

### Fixed
- A request containing bytes that are not valid UTF-8 now gets `-32700 Parse error`. It used to be parsed anyway and then answered with `-32603 Internal error`, because the response could not be generated.

## [2.0.0] - 2026-11-30

**2.0 removes everything the gem used to decide on your behalf.** It registers exactly the methods you tell it to: no name is refused, no name is skipped, nothing is put into the request context unless you put it there, and `rpc.discover` is not answered unless you register it. Every registered method is callable by anyone who can reach the server. Compare `server.methods_list` before and after upgrading; the README has an upgrade table.

### Added
- `Server#expose_discovery` registers `rpc.discover`; `Server#discovery?` tells whether it is registered.
- `Server#openrpc_document` returns the OpenRPC description to the application itself, whether or not discovery is exposed to clients.

### Changed
- **Breaking:** `rpc.discover` is no longer answered by default. In 1.x every server described all of its methods to any client that asked. It is now "Method not found" until you call `server.expose_discovery`. `Extras::Docs` reads the description from the server directly, so it works without exposing discovery and no longer runs middleware.
- **Breaking:** `Transport::Rack` and `Transport::WebSocket` no longer put the Rack env into `request.context` by default. In 1.1.0 every request got `{ rack_env: env }` without being asked. The context is now empty unless you pass `context:`, a callable that receives the env and returns exactly what should be visible. To get the 1.1.0 behaviour back, pass `context: ->(env) { { rack_env: env } }`.
- **Breaking:** `only:` raises `ArgumentError` for a name the target has no public method for. Previously the name was ignored, with a warning only when nothing at all was exposed.
- **Breaking:** the dangerous-method blocklist is removed. `expose` used to refuse any method, namespace or `expose_method` name containing one of 41 words (`open`, `load`, `send`, `system`, `public`, ...). A client can only call a registered name, so the list never protected against clients; it only overruled the developer's own `expose` call. `expose` now registers what the call says: `expose(Kernel)` and `only: [:send]` do exactly that.
- **Breaking:** `expose(target)` no longer skips a method your class defines just because every object has one of the same name. A class that defines a public `to_s`, `inspect` or `send` now gets it registered; use `except:` or `only:` to leave it out. A bare `Object.new` still contributes only the methods defined on it.
- `expose(target, only: [...])` now looks each name up on the target instead of filtering the list of methods `expose` would find by itself, so it reaches inherited and mixed-in methods and any other public method the target responds to.

### Fixed
- A "Method not found" error carried `data: "Internal server error"` unless `expose_errors` was on. It now always carries `data: "Method not found: <name>"`, as the README already described.
- `expose` found no methods on a module that uses `extend self`.
- README: `assert_rpc_success response, 5` (the expected value is the `expected:` keyword), a `params_schema` example whose keys did not match the method's parameter names and so validated nothing, and a `rate_limit` method that does not exist.
- `examples/mcp_server.rb` reported division by zero to the client as a bare "Internal error".

### Internal
- The README's Ruby blocks and every file in `examples/` are now executed by the test suite (`test/test_readme.rb`, `test/test_examples.rb`), so the documentation cannot drift from the code unnoticed.

## [1.1.0] - 2026-11-30

### Added
- `Server#handle` and `Server#handle_parsed` accept `context:`, a Hash that seeds `request.context` for every request in the call (each batch item gets its own copy). This is how a transport tells middleware, `authorize` blocks and rate limiters who the caller is.
- `UltimateJsonRpc.current_request` returns the request being dispatched on the current fiber, so exposed methods can read `request.context`. Previously the context was only visible to middleware, despite the README saying handlers could use it.
- `Transport::Rack` seeds the context with `{ rack_env: env }` and accepts `context:` (a callable taking the env) to build a custom one. `Transport::WebSocket` does the same with the handshake env, and `on_message` accepts `context:`.
- Test helpers `rpc_call` and `rpc_notify` accept `context:`.

### Changed
- Params are now checked against the method's signature before the call, instead of rescuing `ArgumentError` and matching its message. A wrong argument count, missing keyword or unknown keyword still returns `-32602 Invalid params`, and the method no longer runs at all in those cases.
- A method declared with a catch-all signature (`*args`, `**opts`, e.g. a `Forwardable` delegator) accepts any params, so an arity error raised further down is now `-32603 Internal error` rather than `-32602`.

### Fixed
- An `ArgumentError` raised inside a method body whose message starts with "wrong number of arguments" or "missing keyword" (typically a bug in a nested call) was reported to the client as `-32602 Invalid params`. It is now `-32603 Internal error`.
- A callable object that only implements `#call` can now be invoked with named params; previously this failed with an internal error.
- MCP adapter: `initialize`, `notifications/initialized`, `tools/list` and `tools/call` now accept the params real clients send (`protocolVersion`, `capabilities`, `clientInfo`, `cursor`, `_meta`). Previously any `initialize` request carrying params was rejected with `-32602 Invalid params`, so the handshake failed with every real MCP client.

## [1.0.0] - 2026-03-20

### Added
- `TCP#port` accessor for discovering the bound port at runtime

### Changed
- Gem renamed from `reclamo` to `ultimate_json_rpc` (module `Reclamo` → `UltimateJsonRpc`)
- `InvalidParams` error data is now gated by `expose_errors` (same as `InvalidRequest` and `ArgumentError`). `InvalidParams` is a protocol-level schema check, not an application validation error — use `ApplicationError` for business rule violations.

### Fixed
- `Server#freeze` is now idempotent — calling freeze on an already-frozen server no longer raises `FrozenError`
- RBS type signatures now correctly reflect Core/Extras/Transport namespace structure
- RBS `Server` class no longer declares conditional `include` for extras
- Recorder `max_exchanges:` and TCP `MAX_LINE_BYTES` added to RBS type signatures
- `Docs#escape_cell` now escapes newlines in Markdown table cells
- Flaky profiler test with timing-dependent percentile assertion
- Batch-too-large error now uses standard `"Invalid Request"` message with reason in `data` field (JSON-RPC 2.0 conformance)

## [0.3.0] - 2026-03-18

### Added
- Method-level middleware: `server.use(only: ["admin.*"])` and `server.use(except: ["ping"])` to scope middleware to specific methods or namespaces, with glob pattern support
- `UltimateJsonRpc::Transport::Rack` built-in Rack adapter: Content-Type handling, 200/204/405 responses, `require "ultimate_json_rpc/transport/rack"` to opt in
- Test assertion helpers: `assert_rpc_success`, `assert_rpc_error`, `assert_rpc_notification` in `ultimate_json_rpc/test_helpers`
- `UltimateJsonRpc::Transport::Stdio` adapter: newline-delimited JSON-RPC over stdin/stdout with signal handling, `require "ultimate_json_rpc/transport/stdio"`
- Return type annotations: `returns:` keyword on `expose_method` and `returns:` hash on `expose`, appears in `rpc.discover`
- OpenRPC 1.3.2 schema: `rpc.discover` now returns a full OpenRPC document with `openrpc` version, `info` object, and `result` contentDescriptors
- Instrumentation hooks: `server.on(:request)`, `on(:response)`, `on(:error)` for read-only lifecycle observability with duration timing
- Request timeout: `Server.new(timeout: 5)` wraps dispatch in `Timeout.timeout`, returns `-32001 Request timeout` on expiry
- `RequestTimeout` error class and `REQUEST_TIMEOUT` (-32001) constant
- Method deprecation markers: `deprecated: true` or `deprecated: "Use v2"` on `expose_method` and `expose`, appears in `rpc.discover`
- Parameter validation: `params_schema:` on `expose_method` and `expose` for type and enum validation before dispatch, returns `-32602 Invalid params` on mismatch, schemas appear in `rpc.discover` param descriptors
- Concurrent batch execution: `Server.new(concurrent_batches: true)` processes batch items in parallel using threads
- Error catalog: `server.register_error(code, name, description)` registers application error codes that appear in `rpc.discover` under `components.errors`
- Custom JSON serializer: `Server.new(json: Oj)` to swap JSON encoder/decoder, any object responding to `parse` and `generate`
- Method-level authorization: `server.authorize("admin.*") { |req| req.context[:role] == :admin }` with glob patterns and custom error codes
- Structured logging: `require "ultimate_json_rpc/extras/logging"` provides `UltimateJsonRpc::Extras::Logging.new(server, logger)` for logger-agnostic observability
- Request/response recorder: `require "ultimate_json_rpc/extras/recorder"` provides `UltimateJsonRpc::Extras::Recorder.new(server)` capturing exchanges for replay testing, with optional JSONL file output
- MCP (Model Context Protocol) adapter: `require "ultimate_json_rpc/extras/mcp"` provides `UltimateJsonRpc::Extras::MCP.new(server)` for AI tool integration over stdio, mapping methods to MCP tools with schema support
- Rate limiting: `require "ultimate_json_rpc/extras/rate_limit"` provides `UltimateJsonRpc::Extras::RateLimiter.new(server, max:, period:)` with sliding window, per-caller keying, and per-method scoping
- Per-method profiling: `require "ultimate_json_rpc/extras/profiler"` provides `UltimateJsonRpc::Extras::Profiler.new(server)` collecting count, min/max/avg, and p50/p95/p99 per method
- TCP server adapter: `require "ultimate_json_rpc/transport/tcp"` provides `UltimateJsonRpc::Transport::TCP.new(server, port: 4000)` for newline-delimited JSON-RPC over TCP with multi-client threading
- API documentation generation: `require "ultimate_json_rpc/extras/docs"` provides `UltimateJsonRpc::Extras::Docs.new(server).to_markdown` generating Markdown from OpenRPC schema
- Usage examples: `examples/` directory with runnable patterns for Rack, MCP, multi-namespace/versioning, error handling, and testing
- WebSocket adapter: `require "ultimate_json_rpc/transport/websocket"` provides `UltimateJsonRpc::Transport::WebSocket` for JSON-RPC over WebSockets with any Rack-compatible library

### Fixed
- MCP `inputSchema` now always included for zero-parameter tools (MCP spec compliance)
- `handle_parsed` no longer crashes with `TypeError` on Symbol-keyed hashes

### Changed
- `rpc.discover` output restructured: service metadata moved to `info` object (`name` → `info.title`), method `returns` → `result` in OpenRPC contentDescriptor format

## [0.2.0] - 2026-03-18

### Added
- `InvalidParams` error class for explicit -32602 errors from user code
- `expose_method` accepts callable objects (Method, Proc, lambda) as first argument
- `Server#empty?` and `Handler#empty?` convenience methods
- Callable validation: `expose_method` checks that callable responds to `#call`

### Changed
- `MethodNotFound` now has a descriptive Ruby exception message ("Method not found: name")
- `ApplicationError` validates that error code is an Integer
- Request params and id are frozen after construction for immutability
- `ServerError` uses `between?` for range validation (consistency)

## [0.1.0] - 2025-05-01

### Added
- Initial release
- JSON-RPC 2.0 server with `expose`, `expose_method`, and middleware support
- `rpc.discover` built-in introspection
- Batch request handling
- `Server#freeze` for thread-safe immutability
- `Server#call` alias and `#to_proc` for Rack-like usage
- `only:`/`except:` method filtering
- Method descriptions via `descriptions:` option
- Service metadata via `name:` and `version:` options

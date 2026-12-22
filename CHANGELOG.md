# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.2.0] - 2026-12-22

### Security

- Deny a tool call when the client resolves its approval with `{ "approved": false }` or `false`. Earlier versions read only the `resolved` status and ran the tool the person refused. An approval payload that is neither a clear yes nor a clear no, including one with `editedArgs`, now returns HTTP 409 and leaves the interrupt pending. Review [Upgrading](https://rubyllm-ag-ui.wangyaodi.com/upgrading/).
- Require `json` 2.19.9 or newer. Ruby 3.4 and 4.0 ship a version affected by CVE-2026-54696, and the earlier range accepted it. The adapter does not call the affected streaming generator itself.

### Added

- Publish the `{ "approved": boolean }` response schema on approval interrupts, so clients know which answer to send.
- Report `emit_tool_questions` in `RubyLLM::AgUI.config.to_h`.

### Fixed

- Abandon an expired approval with `cancelled`. The adapter used to refuse it while the AG-UI client asks for exactly that, which left the thread stuck.
- Refuse two answers to one approval before recording either. The first used to be recorded and the run then failed.
- Give a fallback model its own message when the first model failed mid-answer. Its text used to continue the failed model's message, and the answer of a fallback that did not stream was lost.
- Leave a user message queued with `Chat#queue` out of the stream. It was reported as assistant text. Conversation summaries, which RubyLLM's unreleased main branch adds as assistant messages, stay private too.
- Stream each event as it is written on Rack 2.2, where `Rack::ETag` held the whole response until the run ended.
- Load one stored run, not every run on the thread, to find the latest in the Active Record store.
- Declare the `zeitwerk` dependency the gem loads.

## [1.1.0] - 2026-12-14

### Added

- Opt in to RubyLLM 2.2 tool questions with `emit_tool_questions`. Return AG-UI 1.0 interrupts with a response schema that carries choice labels and field descriptions, validate choices and typed forms, and keep answers separate from tool approvals.
- Read optional response context with `ResumeEntry#metadata`. The adapter passes only the payload to RubyLLM.
- Reopen a pending question from another client, decline an expired question and record a competing set of replies once in memory or Active Record. A question settled through RubyLLM instead leaves the thread usable. Custom stores can opt in through `Store::QuestionRedemption`.
- Try an offline replacement order with two questions and a separate approval in the [client demo](https://github.com/yorzi/ruby_llm-ag-ui/blob/v1.1.0/examples/client/README.md).

## [1.0.2] - 2026-12-14

### Fixed

- Return non-streaming HTTP errors for conflicting runs and rejected resumes in Rails and the Rack example. Rack hosts can call `Run#prepare` before choosing a response status.
- Save the complete event sequence with the terminal outcome, even when the client disconnects. Reconnect leaves the sequence and revision unchanged.
- Preserve application keys, null members, array positions and booleans in the accepted input and tool progress. Explicit `false` in `state` or `forwardedProps` now differs from omission.
- Validate nested protocol fields before streaming. Strip unknown additions with a warning, normalize legacy binary attachments and preserve provider file handles. Review [Upgrading](https://rubyllm-ag-ui.wangyaodi.com/upgrading/) before retrying requests stored by earlier versions.
- Serve newer 1.x and unrecognized string declarations with a warning and declare AG-UI 1.0 on every start and reconnect, including with the newer Ruby SDK initialization behavior.
- Show refused decisions, expiry and incomplete streams in the offline example. Pin the client to 1.0.5 and its Zod peer to 4.6.6. Verify overlapping tool calls and message snapshot order.

## [1.0.1] - 2026-12-03

### Fixed

- Stream tool arguments on RubyLLM 2.2.3 and associate the result with the same RubyLLM invocation ID across approval, denial, and reconnect.
- Read pending approvals from RubyLLM 2.2 questions. Other pauses still return `unsupported_run_state`. RubyLLM 2.1 keeps its existing approval path.
- Resume Rails approvals saved before RubyLLM 2.2 introduced its pending marker. Check the stored call and its arguments against the authorized chat after reload.
- Preserve the public transport error code when RubyLLM wraps a Faraday timeout or connection failure.

## [1.0.0] - 2026-11-02

The stable integration contract. The public API, configuration, and store
contract proposed in 0.4 are now covered by Semantic Versioning.

### Removed

- Support for Ruby 3.2, which reached end of life in March 2026. The gem now
  requires Ruby 3.3 or newer, and CI tests Ruby 3.3, 3.4, and 4.0.

### Changed

- The durable store finds interrupted runs through the shipped status index,
  instead of loading and parsing every run on the thread for each resume.

### Fixed

- Open a new tool call when a streamed fragment carries a new id under a stream
  index already in use, as RubyLLM does. An OpenAI-compatible server that sends
  each parallel call whole at index 0 no longer has a second call's arguments
  appended to the first call.
- Handle stream refusals in Rails hosts without Active Record, preserving
  unrelated host errors instead of replacing them with a missing constant.
- Honor zero quality and media-range precedence in `SSEWriter.accepts?`.
  Rails refuses an unacceptable stream with 406 before resolving a chat or
  reserving a run, even when a wildcard would otherwise allow streaming.
- Open each streamed tool call of a later tool round in the same turn. Providers
  restart stream indexes in every response, so a second round's arguments were
  sent to the first round's ended call before the new call opened.
- Send streamed tool arguments that concatenate to valid JSON for Anthropic,
  Bedrock, and Gemini. The empty input object that opens an Anthropic or
  Bedrock call is no longer sent before its partial JSON, and a whole Gemini
  call is serialized as JSON instead of Ruby `Hash#to_s` output.
- Defer loading `ActiveRecord::Base` until the host uses the durable store.
  Requiring the gem during a Rails boot no longer loads Active Record before
  the application's configuration.
- Accept a redaction policy object that defines only `#call`, instead of
  failing the run when a tool result or progress update is redacted.
- Refuse input with text that is not UTF-8, or a number JSON cannot represent,
  as `MalformedInputError` (400) instead of raising `JSON::GeneratorError`.
- Release a finished run's response stream. RubyLLM cannot remove callbacks,
  so a chat reused across turns kept every earlier run's stream reachable.

## [0.4.0] - 2026-10-21

### Added

- A proposed public application and custom-store contract, with orchestration
  internals excluded from generated API documentation.
- Explicit RubyLLM 2.1.0 and 2.1.1 CI matrices, and a shared intercepted/live
  OpenRouter harness for text, approval, result association, and reconnect.
- Client-state assertions for one original tool call and one associated result.

### Changed

- Remove the unused `allow_client_history` configuration and diagnostic key.
  Client messages remain untrusted data under host-controlled history policy.
- Reject unsupported `protocol_version` configuration instead of accepting a
  setting that cannot change the producer's fixed 1.0 output.

### Fixed

- Expose the returned reconnect outcome through `Run#record`, without executing
  the chat again. Verify real RubyLLM denial and installed result association.
- Resume real RubyLLM approval without repeating the original tool-call start
  and arguments. Its result keeps the original call id; new calls still stream.
- Isolate and freeze nested input, identity, interrupt, and JSON record values.
  Editing caller-owned data cannot mutate memory-store indexes or bypass a
  record revision; editing published values raises `FrozenError`.

## [0.3.0] - 2026-10-20

### Added

- Explicit stopped-worker recovery with a `worker_lost` outcome, retaining run
  identity and exposing unknown tool effects for host reconciliation.
- Atomic storage revisions and independent-process SQLite reservation,
  approval redemption, conflicting-write, and worker-death tests.
- Exact-run, actor-scoped cancellation and HTTP abort workflows in the offline
  browser example, plus real RubyLLM HTTP timeout and cancellation checkpoints
  verified without a provider connection.

### Fixed

- Continue a live run after its response transport disconnects, preserving the
  real outcome and side-effect identity instead of failing the run on a write.
- Reject stale record writes and preserve uncertain database-write outcomes.
  Disable callbacks even when a producer cannot persist its final record.
- Keep uncertain reservation and approval acknowledgements separate from run
  failures, without executing a provider turn or guessing whether a decision committed.
- Recognize Puma connection failures as disconnected transports and classify
  Faraday timeouts as `transport_timeout` instead of generic transport errors.
- Require JSON 2.x so Rails 8.0 can load a real RubyLLM chat without passing
  a removed `quirks_mode` option to JSON 3.

## [0.2.0] - 2026-10-19

### Added

- Opt-in tool progress as redacted `ACTIVITY_SNAPSHOT` events, with stable
  per-call identity and per-run or global configuration.
- Installed-artifact host checks for generated migrations, RubyLLM model setup,
  actor-scoped chat persistence, and Ruby/Rails run paths.
- A pinned official AG-UI client demo for Ruby and Rails, with browser workflow
  tests, mobile screenshots, and schema validation of consumed events.

### Fixed

- Reconnect an exact completed resume request without redeeming its approval
  again. Changed input still conflicts, and a new run cannot reuse an answered
  interrupt.
- Supply the required actor scope in the opt-in live-provider check and exercise
  its run setup offline, before provider verification.

## [0.1.0] - 2026-10-18

### Added

- Initial gem skeleton: gemspec, Zeitwerk loader, configuration, errors and the
  `RubyLLM::AgUI` namespace.
- Inbound `RunAgentInput` parsing with size and schema bounds.
- RubyLLM 2.x to AG-UI 1.0 mapping for text, tool and lifecycle events, audited
  against the pinned 1.0 schema (31 event types, see `docs/_reference/protocol-coverage.md`).
- Run reservation, approval interrupt/resume and the cancelled outcome.
- An SSE writer and an optional Rails adapter: a controller concern, a durable
  ActiveRecord run store and an install generator.
- Reconnect: a re-sent input for a run that already ended gets `RUN_STARTED`, its
  `STATE_SNAPSHOT` and the recorded terminal event instead of a second run.
- A runnable pure-Ruby Rack example (`examples/pure_ruby`) that works with no
  provider, and a Rails 8 endpoint example (`examples/rails_8`).
- An opt-in live-provider spec (`RUBY_LLM_LIVE=1 bundle exec rspec spec/live`).
- Documentation: architecture, protocol coverage, compatibility, Rails, security,
  licenses and upstream `ag-ui-protocol` issue drafts.
- Versioned GitHub Pages guides and an RDoc API reference.
- Tag-triggered RubyGems trusted publishing with dependency audits, isolated
  package installation checks, and GitHub Release assets.

### Fixed

- Register the install generator under `ruby_llm:ag_ui:install` so Rails can
  resolve the documented command.
- Require patched CGI, DNS resolution, URI and zlib runtime gems so an isolated
  install does not activate older vulnerable Ruby default libraries.
- A second turn on the same chat no longer leaks the previous run's message ids,
  steps and text into its own stream. RubyLLM's callbacks are additive, so the
  callbacks a finished run registered stay attached; a mapper is now final after
  it closes its run.
- A refused request is answered with the status the error names (413 for a body
  past the configured limit, not 400).
- The generated migration targets the host's Rails version instead of a
  hardcoded `7.1`.
- The durable store writes the run record as JSON text the gem encodes, so it no
  longer depends on the host's ActiveSupport JSON encoder (which breaks on
  Rails 8.0 with `json` 3.x).

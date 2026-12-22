---
layout: default
title: "Streaming Runs"
nav_order: 2
description: "Run one RubyLLM chat turn and write ordered AG-UI events as server-sent events."
---

# {{ page.title }}

{{ page.description }}
{: .fs-6 .fw-300 }

After reading this guide, you will know:

* How to connect a host-owned chat, parsed input, scope, and store.
* How a RubyLLM turn becomes ordered AG-UI events.
* What each terminal outcome means.

## Run a Complete Example

The repository includes a scripted chat that emits an approval pause, resumes the tool call, and prints the server-sent events. Run it from the repository root; it does not need a provider key.

```sh
bundle exec rake example
```

In an application, parse the request first, then pass the host-selected chat, parsed input, authenticated scope, and run store to `RubyLLM::AgUI::Run`. Call `stream(to:)` with an IO-like stream. The host builds the chat and authorizes access to the thread; the gem reserves the run identity before provider work.

## Choose a Rack Status Before Streaming

Call `prepare` before returning a streaming response from a Rack application. A changed input under an existing run ID or a rejected resume raises `InputError` with HTTP status 409. An active duplicate raises `StreamError`. Map it to 409 before returning a body.

```ruby
run = RubyLLM::AgUI::Run.new(chat: chat, input: input, scope: scope, store: store)
run.prepare
# In your Rack body's each method, use the same run.
run.stream(to: writer)
```

Preparation reserves the identity without calling the provider. Only prepare a run you intend to stream. If a worker disappears between those steps, follow [Worker Recovery]({% link _advanced/worker-recovery.md %}). You can still call `stream` directly when your host can choose the status up to the first write.

## Event Order

The mapper turns RubyLLM callbacks into AG-UI events. The emitter assigns each event a sequence, persists run state, closes open text or tool events, and writes one JSON event per `data:` line through the SSE writer.

An assistant message opens on its first non-empty chunk and closes before a tool call, phase change, or terminal event. A tool call starts when its id and name are known and ends before the call runs. Its argument deltas concatenate to the JSON arguments the tool receives: streamed fragments go out unchanged, a call a provider sends whole is serialized once, and the empty object some providers open a call with is not sent. Calls from one response can be open at the same time, so assemble arguments by `toolCallId`. One run ends with one terminal result.

## When a Fallback Model Takes Over

A model can fail after its first words reached the client. With `with_fallbacks`, RubyLLM asks the next model for the whole answer. The adapter ends the failed model's text message, tool calls, and step first, so the next answer opens its own message.

The client keeps the partial message above the complete one. The adapter cannot retract it, because it sends no message snapshots. If you show a reloaded conversation, build it from your chat's own messages.

A user message that joins the turn from `Chat#queue` is not streamed. Your client already shows what the person sent.

## Outcomes

* A completed chat ends with `RUN_FINISHED` and a `success` outcome.
* A `requires_approval` pause ends with `RUN_FINISHED` and an `interrupt` outcome.
* `Chat#cancel` ends with `RUN_FINISHED` and a `cancelled` outcome.
* A failure ends with `RUN_ERROR` and a sanitized message and code.
* A pause the protocol cannot express is an error, never a success.

The run record reaches a terminal state before the terminal event is written. If the connection closes in the middle, the record remains available for a later reconnect.

## When the Client Disconnects

The producer detaches a failed transport and continues the same chat turn while
its worker stays alive. A broken connection does not cancel the provider or
undo a tool. The store retains the real success, failure, approval pause, or
cancelled outcome. A retry while the turn is running is refused; after it ends,
the same input and run id receive the recorded outcome without execution.

This also applies when the first write or a flush fails. A terminal write
failure cannot replace an outcome that is already persisted. `SSEWriter` used
directly raises `TransportError`, a subclass of `StreamError`; `Run` handles
that transport error. Mapping and persistence errors are separate failures.

## Check the Client's Accept Header

`SSEWriter.accepts?` checks whether an `Accept` header permits an event stream.
An explicit `text/event-stream;q=0` refuses streaming even with `*/*;q=1`.
A specific media range takes precedence over its wildcard, following
[HTTP quality and media-range rules](https://www.rfc-editor.org/rfc/rfc9110.html#section-12.5.1).
The Rails adapter answers 406 before choosing a chat or reserving a run.

## Next Steps

* [Validating Input]({% link _core_features/input-validation.md %}) - parse untrusted request data.
* [Tool Progress]({% link _core_features/tool-progress.md %}) - publish local tool updates.
* [Cancellation and Timeouts]({% link _core_features/cancellation.md %}) - connect host cancellation to the active chat.
* [Approval and Resume]({% link _core_features/approval-and-resume.md %}) - answer an interrupt on a new run.
* [Reconnects and Run Identity]({% link _core_features/reconnects.md %}) - serve a completed run again.

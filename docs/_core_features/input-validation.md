---
layout: default
title: "Validating Input"
nav_order: 1
description: "Validate a bounded AG-UI request and turn it into immutable values."
---

# {{ page.title }}

{{ page.description }}
{: .fs-6 .fw-300 }

After reading this guide, you will know:

* How to parse a request body and inspect its typed values.
* How unknown members, size limits, and validation errors work.
* Which request values remain untrusted after parsing.

## Parse a Request

`RunAgentInput` arrives as JSON. Parse it before choosing a chat so malformed or oversized input is refused before provider work begins.

```ruby
require 'ruby_llm/ag_ui'

input = RubyLLM::AgUI::Input.parse({
  'threadId' => 'thread-1',
  'runId' => 'run-1',
  'messages' => [{ 'id' => 'm1', 'role' => 'user', 'content' => 'Hello' }]
})

puts [input.thread_id, input.run_id].join('/')
# => thread-1/run-1
```

`Input.parse` accepts a JSON string, a Hash, or a readable stream. The result is immutable. It exposes the accepted values, a canonical digest, and any non-fatal warnings.

## Protocol Versions

If a client declares `1.1`, `1.10`, or a string the adapter cannot interpret, you get a warning in `input.warnings`. You can still run the request. Each `RUN_STARTED` declares the producer version `1.0`, including on reconnect. The accepted input retains the client's declaration. A missing declaration is valid. A non-string value or an unsupported major version such as `2.0` fails before streaming.

## Unknown Members and Limits

By default, the parser strips unknown fields from protocol objects and records their paths in `warnings`. This includes nested messages, tool calls, and content sources. An unknown part or source kind removes the whole part. Set `strict: true` to reject those additions. The parser keeps your application data in state, forwarded properties, metadata, tool parameters, and resume payloads. It also bounds the request body, nesting depth, and counts for messages, tools, and context.

```ruby
input = RubyLLM::AgUI::Input.parse({
  'threadId' => 'thread-1',
  'runId' => 'run-1',
  'messages' => [],
  'clientOnly' => true
})

input.warnings
# => ["stripped unknown RunAgentInput member \"clientOnly\""]
```

Pass `max_bytes:` to set a per-parse body limit. Configure `max_messages`, `max_tools`, and `max_context` on `RubyLLM::AgUI.config`. Invalid JSON, unsupported protocol versions, missing identifiers, and invalid message shapes raise an `InputError` subclass before a run starts.

## Send Valid Tools and Messages

Provide both `name` and `description` for each tool. Include `type: "function"` on each assistant tool call. Omit absent optional fields. If you send a structured tool result, use a list of content parts or encode your application object as JSON text.

Legacy `binary` attachments with a MIME type and data or a URL become image, audio, video, or document parts. You get a warning for each conversion. The adapter uses the normalized input for both the run digest and the start event.

## Parsed Data Does Not Grant Trust

The parser validates shape, not authority. Client-supplied tools are reported by `tool_names` and `client_tools?`, but they are never registered on the chat. The host chooses the model, tools, system prompt, chat history, and authenticated scope. Do not use `thread_id` or `run_id` as authorization by themselves.

## Read a Provider File Handle

When a user message contains an image, audio, video, or document part with a `file` source, read `part.source.value` for the opaque handle. The source also exposes `type`, `provider`, and `mime_type`. The adapter never opens the handle or fetches a URL. Pass the handle only to the provider and account that issued it. Use `input.to_h` for the complete accepted message.

## Next Steps

* [Getting Started]({% link _getting_started/getting-started.md %}) - install and parse a request.
* [Streaming Runs]({% link _core_features/streaming-runs.md %}) - pass a validated input to a RubyLLM chat.
* [Security and Deployment]({% link _advanced/security-and-deployment.md %}) - define the host trust boundary.

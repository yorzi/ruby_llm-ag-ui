---
layout: default
title: "Approval and Resume"
nav_order: 3
description: "Pause a run for host-authorized tool approval and answer the interrupt on a new run."
---

# {{ page.title }}

{{ page.description }}
{: .fs-6 .fw-300 }

After reading this guide, you will know:

* What an approval interrupt contains.
* How the client approves, denies, or abandons it on a new run.
* What the host must authorize again before a tool executes.

## Return an Interrupt

When RubyLLM pauses on `requires_approval`, the run ends with an interrupt outcome. The interrupt identifies the pending tool call and includes a host-owned expiry. The id and expiry below are from a sample run; each run receives new values.

```json
{
  "type": "RUN_FINISHED",
  "threadId": "thread-1",
  "runId": "run-1",
  "outcome": {
    "type": "interrupt",
    "interrupts": [{
      "id": "817cc7a4-c2b4-4393-a25b-09819cf7198a",
      "reason": "tool_call_confirmation",
      "message": "Approve the cancel_order tool call?",
      "toolCallId": "call_cancel_42",
      "expiresAt": "2026-10-18T02:19:38Z",
      "responseSchema": {
        "type": "object",
        "properties": { "approved": { "type": "boolean" } },
        "required": ["approved"]
      }
    }]
  }
}
```

The interrupt does not expose the tool arguments digest used by the server. A client cannot use the response as a permission token.

`responseSchema` tells the client which answer to send. [Tool questions]({% link _core_features/tool-questions.md %}) carry a schema too, so read `reason` to tell the two apart.

## Answer on a New Run

The client sends a new `runId` for the same thread and includes a resume entry. `resolved` means the person answered, and the payload holds the answer.

```json
{
  "threadId": "thread-1",
  "runId": "run-2",
  "messages": [{ "id": "m1", "role": "user", "content": "Cancel order 42." }],
  "resume": [{
    "interruptId": "817cc7a4-c2b4-4393-a25b-09819cf7198a",
    "status": "resolved",
    "payload": { "approved": true }
  }]
}
```

| Entry | Recorded decision | The tool |
| --- | --- | --- |
| `resolved` with `{ "approved": true }` or `true` | `approved` | Runs |
| `resolved` without a payload | `approved` | Runs |
| `resolved` with `{ "approved": false }` or `false` | `denied` | Does not run |
| `cancelled` | `cancelled` | Does not run |

Any other payload raises `ResumeRejectedError` before the run is reserved, and the interrupt stays pending. That includes `editedArgs`: an approval covers the arguments RubyLLM is holding, so the adapter refuses an edit instead of running the original call. Other members beside `approved` are ignored. Answer each interrupt once per run.

The interrupt must still be pending. The tool call id and argument digest must match the call RubyLLM is holding. The host must re-authorize the action before the tool executes. The store records only one decision, so a replay cannot execute the tool twice.

## Abandon an Expired Interrupt

At or after `expiresAt`, the adapter refuses to approve or deny the call. The AG-UI client still wants every open interrupt covered before it starts another run, so send `cancelled` to move the thread on.

```json
{ "interruptId": "817cc7a4-c2b4-4393-a25b-09819cf7198a", "status": "cancelled" }
```

The tool does not run, and the model reads that the call was refused.

## Keep the Original Tool Call

RubyLLM fires its before-tool callback when an approved call executes. The
resume run does not repeat the original `TOOL_CALL_START`, arguments, or end.
Its `TOOL_CALL_RESULT` uses the original `toolCallId`. A later new tool call
still emits its own start and arguments. Keep the client conversation across
both runs so the result can attach to the call shown before the interrupt.

## Next Steps

* [Tool Questions]({% link _core_features/tool-questions.md %}) - ask for input before requesting approval.
* [Streaming Runs]({% link _core_features/streaming-runs.md %}) - follow the event and outcome sequence.
* [Reconnects and Run Identity]({% link _core_features/reconnects.md %}) - understand stored run identity.
* [Security and Deployment]({% link _advanced/security-and-deployment.md %}) - keep approval separate from authorization.

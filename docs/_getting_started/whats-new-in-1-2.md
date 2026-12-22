---
layout: default
title: "What's New in 1.2"
nav_order: -3
description: "Refuse a tool call the way AG-UI describes it, move past an expired approval, and read a fallback model's answer on its own."
---

# {{ page.title }}

{{ page.description }}
{: .fs-6 .fw-300 }

After reading this guide, you will know:

* Which approval answers the adapter accepts.
* How to continue a thread after an approval expires.
* What your client receives when a fallback model answers.

## Refuse a Tool Call

Upgrade if your application uses `requires_approval`. AG-UI clients can refuse a call by resolving its interrupt with a negative answer:

```json
{ "interruptId": "817cc7a4-c2b4-4393-a25b-09819cf7198a", "status": "resolved", "payload": { "approved": false } }
```

Earlier versions read only `resolved` and ran the tool. Version 1.2 records a denial, and the tool does not run. An answer that is neither a clear yes nor a clear no returns HTTP 409 and leaves the approval pending. Each approval now publishes a `responseSchema` that names the answer to send. See [Approval and Resume]({% link _core_features/approval-and-resume.md %}).

## Continue After an Approval Expires

Send `cancelled` for an expired approval. The adapter records that the person abandoned the call, and the thread continues without running the tool. Earlier versions refused this answer, while the AG-UI client accepts no other one.

## Read a Fallback Model's Answer

When a model fails after its first words, `with_fallbacks` asks the next model for the whole answer. That answer now opens its own message. It no longer continues the failed model's text. See [Streaming Runs]({% link _core_features/streaming-runs.md %}).

## Stream on Rack 2.2

Rack 2.2 held the whole response until the run ended. The adapter's headers now let each event through as it is written. You do not need to change your middleware.

## Upgrade

The run table and initializer stay the same. Read [Upgrading]({% link _reference/upgrading.md %}) if your client sends its own approval payload or you maintain a custom store.

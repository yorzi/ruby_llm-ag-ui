---
layout: default
title: Upgrading
nav_order: 2
description: Move a RubyLLM AG-UI application to the next release, one release at a time.
---

# {{ page.title }}

{{ page.description }}
{: .fs-6 .fw-300 }

After reading this guide, you will know:

* How to move between versioned releases.
* Where to find changes that need code updates.

## Move from 1.1.0 to the Next Release

Check what your client sends when a person refuses an approval. Earlier versions read only the status, so `resolved` with `{ "approved": false }` ran the tool. It now records a denial. `resolved` without a payload still approves, and `cancelled` still refuses.

Send `{ "approved": true }` or `{ "approved": false }`, `true` or `false`, or no payload with a `resolved` approval. Any other payload now returns HTTP 409 and leaves the interrupt pending. Earlier versions approved the call. See [Approval and Resume]({% link _core_features/approval-and-resume.md %}).

Approval interrupts now carry `responseSchema`. If your client shows a question form whenever it sees a schema, check `reason` instead: `input_required` asks a question and `tool_call_confirmation` asks for approval.

A custom store must accept `:cancelled` for an expired interrupt in `redeem_interrupt`. Until it does, abandoning an expired approval ends the run with `RUN_ERROR`. The built-in stores need no migration.

## Move from 1.0.2 to 1.1.0

Keep the existing initializer and run table. You can continue using RubyLLM 2.1 for approvals. For [tool questions]({% link _core_features/tool-questions.md %}), use RubyLLM 2.2.3, deploy readers that understand the new interrupt fields to every worker, then enable `emit_tool_questions`. Finish pending questions before rolling back. A custom store needs the [optional question operation]({% link _reference/public-api.md %}) only when you enable this feature.

## Move from 1.0.1 to 1.0.2

The adapter preserves `false` in `state` and `forwardedProps`. Earlier versions stored the same digest for `false` and an omitted field. If you retry a previously stored run with an explicit `false`, expect HTTP 409. The adapter keeps the original record and does not repeat the turn. Check the recorded outcome before you decide whether to start new work.

Include a description for each client tool and `type: "function"` for each assistant tool call. Omit optional protocol fields instead of sending null. Replace untyped tool result objects with text or valid content parts. Malformed known fields now fail before streaming. See [Validating Input]({% link _core_features/input-validation.md %}).

Stripping unknown nested fields and converting legacy attachments can change the digest of a request stored by an earlier version. A changed digest returns HTTP 409. Check the original outcome before you start a new run.

## Move from 1.0.0 to 1.0.1

Upgrade the adapter before updating RubyLLM to 2.2.3. You can keep RubyLLM 2.1.0 or 2.1.1. The adapter uses the existing run table and initializer.

Treat `toolCallId` as opaque. RubyLLM 2.2.3 assigns its own invocation ID. The tool events, approval interrupt, and resumed result use the same ID, which can differ from the provider's. When restoring a chat with a pending approval, keep the original RubyLLM call ID and arguments. Answer the stored interrupt using its `interruptId`. The adapter upgrade test reloads a 1.0.0 completed run and both approval decisions from SQLite. On Rails, load the authorized chat with its registered tools before passing it to the adapter. RubyLLM 2.2 leaves pre-upgrade approvals out of the record’s `pending_questions`. For an existing interrupt, the adapter checks the undecided database row, the host chat’s pending call, and the original arguments before applying the decision. Follow RubyLLM’s database upgrade instructions for its own models.

## Move from 0.4 to 1.0

Update your Gemfile and dependency:

```ruby
gem 'ruby_llm-ag_ui', '~> 1.0'
```

```sh
bundle update ruby_llm-ag_ui
```

1.0 keeps the 0.4 public API, configuration, and store
contract. It needs no SQL migration, and the generated migration and
initializer are unchanged. Records written by 0.4 stay readable: an exact retry
reconnects to a 0.4 run, and a 0.4 interrupt can be resumed after the upgrade.

Clients now receive tool argument deltas that join to valid JSON for every
streamed call. If your client worked around the old `{}` prefix or Ruby
`Hash#to_s` arguments, remove that workaround.

Requiring the gem no longer loads `ActiveRecord::Base` during a Rails boot.
Code that relied on the gem to load Active Record must load it itself.

1.0 requires Ruby 3.3 or newer. Upgrade an application on Ruby 3.2 before you
update the gem; Bundler refuses to install 1.0 on Ruby 3.2.

## Move from 0.3 to 0.4

Update your Gemfile and dependency:

```ruby
gem 'ruby_llm-ag_ui', '~> 0.4.0'
```

```sh
bundle update ruby_llm-ag_ui
```

This release keeps JSON 2.x and the 0.3 store revision contract. It needs no
additional SQL migration. Drain old workers before replacing their code.

Remove assignments to `config.allow_client_history`. The unused setting is
removed, including its diagnostic key. The gem never imports client messages
into the host chat; reconcile history in your host application.

`config.protocol_version` remains `"1.0"`. Assigning any other value now raises
`ConfigurationError` instead of accepting a setting the emitted events ignore.

Nested request and JSON record values are now read-only. In-place edits raise
`FrozenError`. Build a new input, or use record transitions and `store.save`,
instead of mutating ids, snapshots, failure hashes, or interrupt values.
Caller-owned JSON objects remain mutable and do not alias the stored record.

## Older Releases

Read the [0.3 upgrading guide](https://github.com/yorzi/ruby_llm-ag-ui/blob/v0.3.0/docs/_reference/upgrading.md)
for JSON 2.x, worker draining, and the custom-store revision contract.

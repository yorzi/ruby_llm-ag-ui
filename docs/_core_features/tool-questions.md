---
layout: default
title: "Tool Questions"
nav_order: 7
description: "Present a RubyLLM tool question to your client and validate the answer before continuing the call."
---

# {{ page.title }}

{{ page.description }}
{: .fs-6 .fw-300 }

After reading this guide, you will know:

* How to let a tool ask the operator for a choice, with labels.
* How to send a reply and correct invalid input.
* How to keep tool approval separate.

## Ask for a Choice

```ruby
class DraftReplacement < RubyLLM::Tool
  def execute
    item = ask("Which item?", choices: %w[cup plate])
    return "Declined" unless item

    { item: item }
  end
end
```

RubyLLM 2.2.3 can pause a local tool inside `execute`. Register the tool on your authorized chat. Enable questions only when you can show its prompts and choices to this user. They appear on the wire and in your run store. Your client also receives the answer in the next run's input echo.

```ruby
RubyLLM::AgUI::Run.new(chat: chat, input: input, scope: scope, store: store,
                       emit_tool_questions: true).stream(to: stream)
```

Pass the option on the original run and each reply. To enable it for all runs, set `config.emit_tool_questions = true` in `RubyLLM::AgUI.configure`. The default is off. RubyLLM 2.1 keeps its existing approval flow.

## Answer on the Same Thread

Read the interrupt from `RUN_FINISHED.outcome.interrupts`. For the example above, `reason` is `input_required` and `responseSchema` is `{"type":"string","enum":["cup","plate"]}`. Use its `id` in a new run.

```json
{
  "threadId": "order-42",
  "runId": "answer-1",
  "messages": [],
  "resume": [{"interruptId": "copy-the-interrupt-id", "status": "resolved", "payload": "plate"}]
}
```

The adapter checks the stored question, tool call, argument digest and expiry against your scoped chat. A rejected reply raises `ResumeRejectedError` before reservation. Correct the answer and submit it again. An accepted answer records `answered`. Send `cancelled` to decline the question and return `nil` to the tool.

RubyLLM re-enters the tool as it continues. Ask before doing work with side effects. Use a separate [approval]({% link _core_features/approval-and-resume.md %}) for a change that needs authorization. URL prompts and unsupported pauses end with `unsupported_run_state`.

## Label the Choices

```ruby
card = ask("Which card?", choices: { "17" => "River bank", "42" => "Money bank" })
```

Pass a Hash on RubyLLM 2.2.3 when the value means little to a person. `responseSchema` keeps the values in `enum` and adds the labels in `oneOf`.

```json
{
  "type": "string",
  "enum": ["17", "42"],
  "oneOf": [{"const": "17", "title": "River bank"}, {"const": "42", "title": "Money bank"}]
}
```

Show the `title` and send the `const` as the payload. Plain choices have no `oneOf`.

## Ask Again on the Same Call

```ruby
details = ask("How many and where?") do
  integer :quantity
  string :ship_to
  boolean :gift_wrap
end
return "Declined" unless details
```

Place the second question after the item check in `execute`. The next interrupt has a fresh id and the same `toolCallId`. Send an object such as `{"quantity":2,"ship_to":"desk","gift_wrap":false}` as the payload. Keep client metadata beside the payload. RubyLLM returns the field names as symbols to the tool.

The adapter supports string, integer, number and boolean fields, including choices. A single field named `answer` takes a scalar. Otherwise send the named fields as an object. Follow the exact keys, required fields and JSON types in `responseSchema`. RubyLLM also checks blank values and choices.

`responseSchema` includes each field's title, description and default. It leaves out limits such as `minimum` and `max_length`, and neither the adapter nor RubyLLM enforces them. Validate those limits and your business rules in the tool.

If several calls ask questions together, send one resume entry for each pending question in a single run. Entries can arrive in any order. The server matches ids and validates the entire set before recording any answer. Submit a separate approval only when the server requests it.

## Reopen or Abandon a Question

```ruby
record = store.latest_interrupted(scope: scope, thread_id: thread_id)
prompts = Array(record&.pending_interrupts).map { |item| item.to_protocol.as_json }
```

Authenticate the reader and authorize the thread first. Return the pending prompts from a read-only host endpoint. Rebuild the same scoped chat with its tools when you receive the reply. A new client needs no previous run input.

Answer or decline the pending questions before starting another turn on this thread. An identical retry returns the saved outcome without extending the deadline. At or after `expiresAt`, send only `{"interruptId":"…","status":"cancelled"}` to abandon a question. You cannot submit an answer after expiry. An approval still rejects both decisions once expired. Never interpret a missing answer as consent.

Your application can also settle a question through RubyLLM, with `chat.answer` or its chat UI. The adapter then refuses an answer to the old prompt and lets the next turn proceed. If another question still waits, send `cancelled` for the settled prompt beside your answer to the open one. Cancelling a settled prompt changes nothing on the chat.

## Choose a Store

Both built-in stores implement the optional `redeem_questions(source:, decisions:, now:)` operation. It records decisions by interrupt id against a single revision of the latest interrupted run. Only the winner may continue the chat. A custom store with atomic revision checks in `save` can include `RubyLLM::AgUI::Store::QuestionRedemption`. Existing stores can omit it and keep serving approvals.

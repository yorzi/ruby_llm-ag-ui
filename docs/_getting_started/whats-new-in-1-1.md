---
layout: default
title: "What's New in 1.1"
nav_order: -2
description: "Answer a RubyLLM tool question from a second AG-UI client, then approve a reviewed draft."
---

# {{ page.title }}

{{ page.description }}
{: .fs-6 .fw-300 }

After reading this guide, you will know:

* How to enable questions on a RubyLLM 2.2 chat.
* How to continue an order from another client.
* Which responsibilities stay with your application.

## Ask Which Item to Replace

```ruby
class Replacement < RubyLLM::Tool
  def execute
    item = ask("Which item?", choices: %w[cup plate])
    return "Declined" unless item

    { item: item }
  end
end
```

Enable `emit_tool_questions` for the chat's runs. When the call pauses, read `responseSchema` on the interrupt. Send the choice as `resume[].payload` with the interrupt id and a fresh run id. Pass a Hash of choices when a person needs labels. The adapter still speaks AG-UI 1.0. See [Tool Questions]({% link _core_features/tool-questions.md %}) for typed fields, invalid replies and expiry.

## Continue on Another Client

In the [client example]({% link _advanced/client-example.md %}), select **Replace an item** and choose a product. Open the link in another browser to complete the form. Check the item, quantity and destination before you approve the order change. An invalid answer leaves the original question open.

For a Rails handoff, persist your chat and load it with the same tools for the authorized actor. Read the pending interrupts from the shared run store. Keep an idempotency key for the order change. A recorded answer alone cannot guarantee that your business operation ran.

## Upgrade

Questions are off by default. RubyLLM 2.1 approvals and existing custom stores keep working. Read [Upgrading]({% link _reference/upgrading.md %}) before enabling this feature across workers.

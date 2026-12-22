---
layout: default
title: Release History
nav_order: 9
guide: false
description: Review RubyLLM AG-UI releases, newest first, with highlights and upgrade guidance.
---

# {{ page.title }}

{{ page.description }}
{: .fs-6 .fw-300 }

{% if site.docs_unreleased %}This build follows `main` for version `{{ site.version }}` development. Select Stable in the version menu for the published release.
{% else %}This documentation describes version `{{ site.version }}`. Use its tag and release notes to identify the exact source.
{% endif %}

| Release | Date | Highlights |
| --- | --- | --- |
| [1.2.0](https://github.com/yorzi/ruby_llm-ag-ui/releases/tag/v1.2.0) | 2026-12-22 | [Approval answers]({% link _getting_started/whats-new-in-1-2.md %}): a refused approval never runs its tool, an expired one can be abandoned, and a fallback model's answer has its own message. See [Upgrading]({% link _reference/upgrading.md %}). |
| [1.1.0](https://github.com/yorzi/ruby_llm-ag-ui/releases/tag/v1.1.0) | 2026-12-14 | [Tool questions]({% link _getting_started/whats-new-in-1-1.md %}): opt-in choices and typed forms, answers from a second client, and approval kept separate. See [Upgrading]({% link _reference/upgrading.md %}). |
| [1.0.2](https://github.com/yorzi/ruby_llm-ag-ui/releases/tag/v1.0.2) | 2026-12-14 | HTTP refusals before streaming, consistent reconnect sequences, preserved application data, and stricter input validation. See [Upgrading]({% link _reference/upgrading.md %}). |
| [1.0.1](https://github.com/yorzi/ruby_llm-ag-ui/releases/tag/v1.0.1) | 2026-12-03 | RubyLLM 2.2.3 tool streaming and approval, Rails approval recovery after upgrade, and transport error classification. See [Upgrading]({% link _reference/upgrading.md %}). |
| [1.0.0](https://github.com/yorzi/ruby_llm-ag-ui/releases/tag/v1.0.0) | 2026-11-02 | [Stable integration contract]({% link _getting_started/whats-new-in-1-0.md %}): streamed tool calls fixed across provider protocols, Ruby 3.3 or newer, and a rehearsed upgrade from 0.4 |
| [0.4.0](https://github.com/yorzi/ruby_llm-ag-ui/releases/tag/v0.4.0) | 2026-10-21 | [API and compatibility]({% link _reference/whats-new-in-0-4.md %}): effective configuration, immutable records, and real-chat approval verification |
| [0.3.0](https://github.com/yorzi/ruby_llm-ag-ui/releases/tag/v0.3.0) | 2026-10-20 | [Lifecycle and worker recovery]({% link _reference/whats-new-in-0-3.md %}): disconnect handling, scoped cancellation, and conditional durable writes |
| [0.2.0](https://github.com/yorzi/ruby_llm-ag-ui/releases/tag/v0.2.0) | 2026-10-19 | [Client workflows and tool progress]({% link _reference/whats-new-in-0-2.md %}): opt-in redacted progress, a real-client demo, and completed resume reconnect |
| [0.1.0](https://github.com/yorzi/ruby_llm-ag-ui/releases/tag/v0.1.0) | 2026-10-18 | [First release]({% link _reference/whats-new-in-0-1.md %}): AG-UI event mapping, approval and resume, cancellation, reconnect, and the optional Rails adapter |

To move an application from one release to the next, follow [Upgrading]({% link _reference/upgrading.md %}).

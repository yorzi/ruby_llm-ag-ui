# Roadmap after 1.0

The current release is [1.2.0](https://github.com/yorzi/ruby_llm-ag-ui/releases/tag/v1.2.0). The gem and AG-UI have independent version numbers. The host owns the chat, history, tool permissions and business effects.

See the [public contract](docs/_reference/public-api.md), [compatibility evidence](docs/_reference/compatibility.md), [upgrade guide](docs/_reference/upgrading.md) and [completed 1.0 plan](https://github.com/yorzi/ruby_llm-ag-ui/blob/v1.0.2/ROADMAP.md).

## 1.0.2 · Released 2026-12-14

- [x] Return HTTP 400 for malformed input and 409 for conflicts or rejected resumes before streaming on Rack and Rails. Reserve a run once and replay completed outcomes without executing the tool again.
- [x] Save the terminal sequence before writing it. Preserve the sequence and revision across retries and disconnected writers in memory and Active Record.
- [x] Preserve application keys, nulls and booleans in echoed input and progress. Distinguish explicit false from omission and refuse ambiguous legacy retries.
- [x] Validate nested protocol fields, preserve file handles and normalize legacy attachments. Accept newer 1.x declarations with a warning and emit AG-UI 1.0 on both Ruby SDK versions tested.
- [x] Pin the demo client to 1.0.5 with Zod 4.6.6. Cover overlapping calls, snapshot order, expiry, refused decisions and incomplete streams in the browser.

[CI](https://github.com/yorzi/ruby_llm-ag-ui/actions/runs/49221265307), [publication](https://github.com/yorzi/ruby_llm-ag-ui/actions/runs/49221652079) and [documentation](https://github.com/yorzi/ruby_llm-ag-ui/actions/runs/49222046885) passed. The [published gem](https://rubygems.org/gems/ruby_llm-ag_ui/versions/1.0.2) was verified in a separate host.

## 1.1.0 · Answer a tool's questions from another client · Released 2026-12-14

A support agent asks which item to replace, then asks for quantity and destination. A second browser can reopen the same question. The operator reviews the draft before a separate approval applies the order change. RubyLLM already offers a [Rails question view](https://github.com/crmne/ruby_llm/blob/v2.2.3/lib/generators/ruby_llm/chat_ui/templates/views/questions/_question.html.erb.tt). Focus on teams with an existing, independently built AG-UI frontend.

- [x] **Choice.** Opt in to local RubyLLM 2.2 questions. The [order demo](examples/client/README.md) sends an [AG-UI 1.0 interrupt](https://docs.ag-ui.com/spec/1.0/basic/patterns/interrupt-resume) with `responseSchema`. A rejected answer leaves the question open.
- [x] **Typed forms.** Collect quantity and destination on the same tool call. Bind answers to the scoped question and its fields. Validate a set of replies by interrupt id in any order. Keep metadata separate.
- [x] **Recovery.** Reopen the form in a new client. Exercise competing Rails workers with an [installed-gem probe](scripts/persisted_question_probe.rb). Allow expired questions to be abandoned. Keep the store capability optional.
- [x] **Order outcome.** Race two valid answers, retry the winner and apply a reviewed replacement once after separate approval. Cover stale answers, denial and cancellation in the [offline fixture](spec/integration/replacement_spec.rb). [RubyLLM re-enters the tool](https://github.com/crmne/ruby_llm/blob/v2.2.3/lib/ruby_llm/tool.rb#L530-L546), so the host asks first and owns the effect's idempotency key.

See the [question guide](docs/_core_features/tool-questions.md). The host still authenticates the reader, restores its scoped chat and tools, exposes a read-only pending view and authorizes the change. The adapter handles reply validation and redemption. The browser uses a synthetic order in memory. The separate Rails probe reloads a real persisted chat.

Borrow server-side validation and competing-answer tests from [Cloudflare Agents](https://github.com/ag-ui-protocol/ag-ui/releases/tag/release/2026-12-03) and the separation of host tools from client tools in [Strands](https://github.com/ag-ui-protocol/ag-ui/releases/tag/release/2026-12-08). Keep their adapter-specific answer formats separate. The [Vercel AI SDK](https://ai-sdk.dev/docs/ai-sdk-ui/chatbot-tool-usage) also separates interactive tool results from approval. [LangGraph interrupts](https://docs.langchain.com/oss/python/langgraph/interrupts) illustrate why the work before a pause needs to be repeatable.

## 1.2.0 · Record the answer the person gave · Released 2026-12-22

- [x] Deny a tool call when the client resolves its approval with a refusal. Refuse an answer that is neither a clear yes nor a clear no, and publish the expected answer as `responseSchema`.
- [x] Let an expired approval be abandoned, as the official client requires.
- [x] Keep a fallback model's answer apart from the failed model's partial text. Keep queued user messages out of the stream.
- [x] Stream each event as it is written on Rack 2.2.

## 1.3 · Review a shared draft

Schedule this when a host needs two views of the same order. Start with a host-projected `STATE_SNAPSHOT` of fields the viewer can read. The order owns its business revision. The run store's revision protects record writes. Add [atomic JSON Patch deltas](https://docs.ag-ui.com/spec/1.0/basic/patterns/snapshots) only after clients can recover a missing revision.

Accept the feature when two clients converge after an edit and a missed update, a stale edit is refused, and a fresh client can recover the authoritative snapshot without running a tool. Leave the 1.0 retry path intact. Compare the [Pydantic AI adapter](https://pydantic.dev/docs/ai/integrations/ui/ag-ui/) for typed state. [RailsToolViews](https://github.com/yorzi/rails_tool_views) and [OpenUI Rails](https://github.com/yorzi/openui-rails) can remain optional rendering examples.

## Later · Observe a host-owned job

Wait for a host with a job that outlives its request. Prototype an authorized, read-only observer. Restore the last question and outcome after a worker change, measure retained bytes and catch-up latency, and test history expiry with a snapshot fallback. Keep uncertain effects visible for [host recovery](docs/_advanced/worker-recovery.md). The [SSE binding](https://docs.ag-ui.com/spec/1.0/basic/transports/http-sse#no-resumption) has no stream resumption. Any cursor belongs to a separate host contract.

Keep emitting the [frozen 1.0 schema](spec/fixtures/schema/ag-ui-1.0.schema.json). Revisit tool-level `error` when the [AG-UI 1.1 draft](https://docs.ag-ui.com/spec/draft/changelog) freezes and RubyLLM provides a reliable failure signal. Leave encrypted reasoning, synthetic subagent events, client tool execution and job scheduling outside this plan.

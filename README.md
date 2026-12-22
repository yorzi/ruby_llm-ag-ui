# ruby_llm-ag_ui

[![CI](https://github.com/yorzi/ruby_llm-ag-ui/actions/workflows/ci.yml/badge.svg)](https://github.com/yorzi/ruby_llm-ag-ui/actions/workflows/ci.yml)

Connect [RubyLLM](https://rubyllm.com) chats to [AG-UI](https://docs.ag-ui.com)
clients over Server-Sent Events. The gem handles streaming text, tool calls, approval and resume,
cancellation outcomes, and run identity. Use it from plain Ruby or with the
optional Rails adapter.

Your application provides authentication, tool permissions, chat history, and
the model. This is an unofficial community project, independent of the
RubyLLM and AG-UI maintainers.

**[Documentation](https://rubyllm-ag-ui.wangyaodi.com/)** ·
[Getting started](https://rubyllm-ag-ui.wangyaodi.com/getting-started/) ·
[Rails guide](https://rubyllm-ag-ui.wangyaodi.com/rails-integration/) ·
[Compatibility](https://rubyllm-ag-ui.wangyaodi.com/compatibility/)

## Install

```ruby
gem 'ruby_llm-ag_ui', '~> 1.2'
```

Run `bundle install` after adding the gems. Version 1.2.0 supports RubyLLM 2.1.0, 2.1.1, and 2.2.3. It requires Ruby >= 3.3 and `ag-ui-protocol` 0.2.x.

If you store runs, check the [upgrade guide](https://rubyllm-ag-ui.wangyaodi.com/upgrading/) before retrying requests from versions before 1.0.2. The adapter validates nested fields and distinguishes explicit `false` from omission.

Upgrade to 1.2 if you use tool approvals. Earlier versions could run a tool the person refused. See [what's new](https://rubyllm-ag-ui.wangyaodi.com/whats-new-in-1-2/).

Enable opt-in [tool questions](https://rubyllm-ag-ui.wangyaodi.com/tool-questions/) on RubyLLM 2.2.3. Try the [offline order example](https://github.com/yorzi/ruby_llm-ag-ui/blob/v1.2.0/examples/client/README.md) from a checkout.

## Stream a run

Pass a chat authorized for the current actor, a shared run store, and an
IO-like response stream from your application:

```ruby
require 'ruby_llm/ag_ui'

input = RubyLLM::AgUI::Input.parse(request_body)
chat = authorized_chat_for(current_user, input.thread_id)

RubyLLM::AgUI::Run.new(
  chat: chat,
  input: input,
  scope: "actor:#{current_user.id}",
  store: run_store
).stream(to: response_stream)
```

Build `scope` from authenticated identity. See the
[streaming guide](https://rubyllm-ag-ui.wangyaodi.com/streaming-runs/) for setup
and the [examples](https://github.com/yorzi/ruby_llm-ag-ui/tree/v1.2.0/examples) for integration code.

## Development

```sh
bundle install
bundle exec rspec
bundle exec rubocop
bundle exec rake example # offline approval and resume demo, no API key needed
```

The default suite is offline. Real client and provider verification is tracked
in the [compatibility guide](https://rubyllm-ag-ui.wangyaodi.com/compatibility/).
See [CONTRIBUTING.md](CONTRIBUTING.md) for development and documentation rules,
[ROADMAP.md](https://github.com/yorzi/ruby_llm-ag-ui/blob/main/ROADMAP.md) for the proposed releases after 1.0, and
[CHANGELOG.md](CHANGELOG.md) for shipped changes.

## License and security

[MIT](LICENSE.txt). See the
[third-party notices](https://rubyllm-ag-ui.wangyaodi.com/third-party-notices/)
and report vulnerabilities through [SECURITY.md](SECURITY.md).

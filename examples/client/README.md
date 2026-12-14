# Offline client demo

The official `@ag-ui/client` consumes the gem's SSE through plain Ruby and
Rails endpoints. Chats and order effects are synthetic; no provider key is used.

```sh
bundle install
npm ci
npm run build:demo
bundle exec ruby examples/client/server.rb
```

Open <http://127.0.0.1:3199>. Use `Ctrl-C` to stop. The host creates and removes
its temporary SQLite database. `X-Demo-Actor` selects a fixture identity only;
replace that mechanism in a real application.

On RubyLLM 2.2.3, choose **Replace an item**. Pick a cup or plate, then open the pending form in another client using the link below it. Review the draft before approving it. The synthetic host keeps the chat and idempotency keys in memory. Its read-only `/pending` endpoint returns the actor's outstanding prompts without replaying a run.

Run `bin/check-browser` for the automated workflows and fixture screenshots.
Try **Cancel server run** and **Disconnect stream** during tool progress to
compare server cancellation with HTTP abort. See the
[client guide](https://rubyllm-ag-ui.wangyaodi.com/client-example/)
for details, limitations, and browser setup.

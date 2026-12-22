# Contributing

Thanks for helping. This is an unofficial community gem; small, focused changes
with tests are the easiest to accept.

## Getting started

```bash
bundle install
bin/check
```

## Ground rules

- **Do not fork the AG-UI schema.** Where `ag-ui-protocol` lacks a 1.0 shape,
  emit a schema-valid event and open an upstream issue before a PR. The known
  gaps (the JSON input parser, the cancelled outcome, subagent events, the
  `RUN_STARTED` `protocolVersion`) are tracked in
  [docs/_reference/protocol-coverage.md](docs/_reference/protocol-coverage.md), with issue drafts in
  [docs/.internal/upstream/](https://github.com/yorzi/ruby_llm-ag-ui/tree/main/docs/.internal/upstream).
- **Never load Rails from the core.** `require 'ruby_llm/ag_ui'` must not load
  Rails, open a network connection, or read provider credentials. There is a
  spec that asserts this.
- **Do not define or reopen top-level `AgUi`.** That namespace is owned by the
  separate `ag-ui` gem. Inside `RubyLLM::AgUI`, refer to the protocol SDK as
  `::AgUiProtocol`, and write `::Rails` for the framework.
- **Do not weaken trust boundaries.** No invented events, no raw exception text
  or secrets in SSE or logs, and no approval that is not bound to the tool call
  it approves.
- Follow the [Semantic Versioning](https://semver.org) policy and add a
  CHANGELOG entry for user-visible changes.

## Tests

Run focused specs first, then `bin/check`. For client or demo changes, also run
`bin/check-browser` and inspect its screenshots. The browser suite uses synthetic
fixtures, a real AG-UI client, and a temporary local server. Keep artifacts in
ignored `tmp/`. Use `bin/check --package --browser` for the full local check,
or `bin/check-browser --grep "rails: approval"` for one browser workflow.
The package probe installs the artifact outside the checkout using available
development dependencies; `bin/verify-package` separately tests clean dependency
resolution. Shut down all task-owned processes when the check finishes.

Before a release, build the gem and run `bundle exec ruby bin/verify-upgrade` with the downloaded previous release's gem path. For the 1.2.0 checks, test 1.0.0, 1.0.1, 1.0.2 and 1.1.0. Install RubyLLM 2.1.1 alongside the candidate bundle's 2.2.3 so each subprocess can activate its own version. The offline probe uses a shared temporary SQLite database.

Every behavior change needs a test, and lifecycle, identity and security changes
need their negative case too. The acceptance IDs (FR-01..FR-08) are referenced
in spec descriptions. Offline CI uses fakes; live provider tests are opt-in and
never required:

```bash
RUBY_LLM_LIVE=1 bundle exec rspec spec/live
```

Load provider credentials through your environment or an untracked env file,
never through command-line arguments. See the
[compatibility guide](https://rubyllm-ag-ui.wangyaodi.com/compatibility/) for
what each check establishes.

## Documentation

- Keep README to the project introduction, installation, one example, and links.
- Keep usage, configuration, compatibility, and API details in `docs/`, the
  source of the documentation site. Link to a guide instead of copying it.
- Keep contributor rules here, shipped changes in [CHANGELOG.md](CHANGELOG.md),
  and proposed work in [ROADMAP.md](https://github.com/yorzi/ruby_llm-ag-ui/blob/main/ROADMAP.md).
- Change a public API's guide in the same commit. Follow [AGENTS.md](https://github.com/yorzi/ruby_llm-ag-ui/blob/main/AGENTS.md)
  and build with `docs/bin/build.sh` before submitting documentation changes.
- Keep example READMEs specific to running or adapting that example.

## Commit style

Conventional Commits (`feat:`, `fix:`, `docs:`, `test:`, `chore:`, `refactor:`),
one coherent change per commit.

## Releasing

Maintainer only. Match `lib/ruby_llm/ag_ui/version.rb` and the documentation
version, add the version to CHANGELOG, and run the package checks in
[Releasing](docs/_reference/releasing.md). Push the completed commit and its
matching `vX.Y.Z` tag. The `Release Gem` workflow verifies the tag, publishes
through RubyGems trusted publishing, and creates the GitHub Release.

# Changelog

## 0.1.0

The first release.

- Policies with named rules: `allow!`, `deny!` and `require_approval!`. A tool without a policy is denied.
- `RailsAiGate.perform!` for plain Ruby, and `RailsAiGate.guard` and `RailsAiGate.resume` for RubyLLM chats.
- Approvals that expire if nobody decides in time. Nobody may decide until `config.authorize_approver` is set.
- Executions, apart from approvals: a call starts at most once, and only a paused one can resume.
- `side_effects: true` for tools that move money or change records. Their calls need an id, and RubyLLM tools must
  take `tool_call:` to use as an idempotency key.
- `RailsAiGate.check!` and `RailsAiGate.authorize` for code that runs the tool itself. They are not dry runs.
- An append-only, hash-chained audit log with redacted arguments.
- `rails_ai_gate:install` and `rails_ai_gate:policy` generators.
- `bin/demo`, which installs the gem in a new Rails app and takes a fake refund through it.
- RSpec matchers and Minitest assertions.

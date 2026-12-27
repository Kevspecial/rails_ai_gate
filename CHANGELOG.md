# Changelog

## Unreleased (0.1.0)

- Policies with named rules: `allow!`, `deny!` and `require_approval!`. A tool without a policy is denied.
- `RailsGate.check!` and `RailsGate.authorize` for plain Ruby, and `RailsGate.guard` for RubyLLM chats.
- Approvals that a named role approves or rejects, that can expire, and that are good for one call.
- An append-only, hash-chained audit log with redacted arguments.
- `rails_gate:install` and `rails_gate:policy` generators.
- RSpec matchers and Minitest assertions.

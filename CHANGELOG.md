# Changelog

## Unreleased (0.1.0)

- Policies with named rules: `allow!`, `deny!` and `require_approval!`. A tool without a policy is denied.
- `AgentGate.check!` and `AgentGate.authorize` for plain Ruby, and `AgentGate.guard` for RubyLLM chats.
- Approvals that a named role approves or rejects, that can expire, and that are good for one call.
- An append-only, hash-chained audit log with redacted arguments.
- `agent_gate:install` and `agent_gate:policy` generators.
- RSpec matchers and Minitest assertions.

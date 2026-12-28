# Security policy

## Report a vulnerability

Please do not open a public issue. [Report it privately on GitHub](https://github.com/Kevspecial/rails_ai_gate/security/advisories/new) instead.

Say which version you use, what an attacker can do, and how to reproduce it. A failing spec is ideal. Leave out real
customer data and keys.

These count as vulnerabilities, among others:

- a tool call that runs although no rule allows it, or without the approval a rule asks for
- a person who decides an approval although `config.authorize_approver` says no
- a call that starts twice with the same `call_id`, or a paused one that resumes twice
- a change to the audit log that `verify_chain!` misses, beyond the limits in [the docs](docs/execution.md#audit-log)
- a redacted argument that is stored or shown

## Supported versions

Fixes go into the latest release. Until 0.1.0 is out, that is the `main` branch.

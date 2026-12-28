# rails_ai_gate

[![CI](https://github.com/Kevspecial/rails_ai_gate/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Kevspecial/rails_ai_gate/actions/workflows/ci.yml)

**Pundit for AI agents.** Every tool call is allowed, sent to a person for approval or blocked, by a rule you can name.

Your Rails agent can issue refunds, email customers and change records. Between a prompt injection and a real side
effect there is often only "the model decided". rails_ai_gate puts your own rules there, and writes down every decision
in your own database.

```ruby
class RefundPolicy < ApplicationAgentPolicy
  tool :issue_refund, side_effects: true

  rule :own_account do
    deny! "order belongs to another account" unless order.account_id == actor.account_id
  end

  rule :small_refund do
    allow! if args[:amount_cents].between?(1, 50_00)
  end

  rule :large_refund do
    require_approval! from: :support_lead, expires_in: 4.hours
  end

  private

  def order = Order.find(args[:order_id])
end
```

Rules run from top to bottom, and the first to decide wins. If no rule decides, a rule raises an error, or a tool has
no policy at all, the call is denied.

## Quickstart

rails_ai_gate is not on RubyGems yet. Until the first release, install it from GitHub:

```ruby
gem "rails_ai_gate", github: "Kevspecial/rails_ai_gate"
```

```bash
bin/rails g rails_ai_gate:install --agent SupportAgent  # migration, initializer, base policy, resume job
bin/rails g rails_ai_gate:policy Refund issue_refund    # app/agent_policies/refund_policy.rb
bin/rails db:migrate
```

**In plain Ruby**, wrap the side effect in `perform!`:

```ruby
key = "refund-request-#{request.id}"

RailsAiGate.perform!(tool: :issue_refund, args: { order_id: 4471, amount_cents: 120_00 }, actor: current_user,
                     call_id: key) do
  Payments.refund(4471, 120_00, idempotency_key: key)
end
```

It runs the block only if a rule allows the call, and otherwise raises `RailsAiGate::Denied` or
`RailsAiGate::ApprovalRequired`.

**With [RubyLLM](https://github.com/crmne/ruby_llm)**, guard the chat:

```ruby
chat = SupportAgent.create!
RailsAiGate.guard(chat, actor: current_user)

chat.ask "I want a refund for order 4471"
```

Allowed calls run. For denied calls, the model gets the rule and the reason. Calls that need approval pause the chat
until someone decides.

Nobody can approve anything until you say who may, in `config.authorize_approver`.

Then read:

- [Approvals](docs/approvals.md): who may approve, deadlines, resuming a chat and testing your policies.
- [Execution](docs/execution.md): what "at most once" covers, idempotency keys and the audit log.

## Demo

**The gem supports Rails 7.2+, but the demo needs Rails 8+.**

```bash
gem install rails
bin/demo
```

From a clone of this repo, [`bin/demo`](bin/demo) installs the gem in a new Rails app and takes a fake refund through
it. One process asks, a second approves, and a new Solid Queue worker resumes the chat. It needs no API key, and ends
with the decision trail:

```
process 25939: paused, RefundPolicy#large_refund wants a support_lead
process 25946: Acme lead: approved
process 25964 (the worker) refunded 90000 cents
running it again: issue_refund is not allowed (RefundPolicy#large_refund): this call already ran

Decision trail
1  approval_requested  RefundPolicy#large_refund  asked by User#1
2  approval_granted    RefundPolicy#large_refund  asked by User#1  approved by User#2  Verified with customer
3  allowed             RefundPolicy#large_refund  asked by User#1  approved by User#2
4  finished            RefundPolicy#large_refund  asked by User#1  approved by User#2
5  denied              RefundPolicy#large_refund  asked by User#1  approved by User#2  this call already ran
The chain of 5 rows is intact.
```

The app's code is in [`demo/`](demo), and CI runs it on every push.

## Compatibility

| | Supported |
| --- | --- |
| Ruby | 3.2+ |
| Rails | 7.2+ |
| Database | PostgreSQL or SQLite |
| RubyLLM, if you use it | 2.3+ |

## Limits

- **It cannot tell whether a refund went through.** `finished` in the log means that the tool returned, not that the
  refund or other external action succeeded.
- **It cannot make a tool safe to retry.** It starts a call at most once, but a tool can still time out after the money
  has moved. The tool itself must use an [idempotency key](docs/execution.md#idempotency-keys).
- **Parallel tool calls on SQLite with Rails 7.2.** Rails 7.2 freezes the whole process while one thread waits for
  SQLite, so calls that run in threads can fail with "database is locked". Use Rails 8.0+ or PostgreSQL for those.
- **Tools the provider runs**, such as web search. Your app never sees those calls, so `guard` refuses a chat that has
  them unless you pass `allow_provider_tools: true`.
- **Pausing MCP tools.** Policies can allow or deny them. A rule that asks for approval blocks the call instead.
- **RubyLLM's built-in tools**, such as `run_code` and its file tools, need a policy like any other.
- It does not detect prompt injection or check what the model writes. It limits what a fooled model can do.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities as [SECURITY.md](SECURITY.md) describes, not in an issue.

## License

[MIT](LICENSE)

---

The Rails trademarks are the intellectual property of David Heinemeier Hansson, and exclusively licensed to the Rails
Foundation. Uses of 'Rails' and 'Ruby on Rails' in this project are for identification purposes only and do not imply
an endorsement by or affiliation with Rails, the trademark owner, or the Rails Foundation.

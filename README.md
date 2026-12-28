# rails_ai_gate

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

## See it work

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

## Install

rails_ai_gate is not on RubyGems yet. Until the first release, install it from GitHub:

```ruby
gem "rails_ai_gate", github: "Kevspecial/rails_ai_gate"
```

```bash
bin/rails g rails_ai_gate:install --agent SupportAgent  # migration, initializer, base policy, resume job
bin/rails g rails_ai_gate:policy Refund issue_refund    # app/agent_policies/refund_policy.rb
bin/rails db:migrate
```

`--agent` names the RubyLLM agent whose chats the resume job carries on. Without one, add
the line that loads your chat to `app/jobs/resume_agent_job.rb` and turn on `config.resume_job`.

Needs Ruby 3.2+, Rails 7.2+, and PostgreSQL or SQLite. The RubyLLM adapter needs RubyLLM 2.3+.

## Guard a RubyLLM chat

```ruby
chat = SupportAgent.create!
RailsAiGate.guard(chat, actor: current_user)

chat.ask "I want a refund for order 4471"
```

- **Allowed** calls run as usual.
- **Denied** calls do not run. The model gets the rule and the reason, so it can explain instead of crashing.
- Calls that **need approval** pause the chat until someone decides.

This also works with a plain `RubyLLM.chat` or an `acts_as_chat` record. Pass `session: ticket` to file the decisions under a record
of your own.

RubyLLM can pause a tool for approval by itself. rails_ai_gate adds the rules that decide when to, who may approve, and
the record of what happened.

## Approvals

```ruby
approval = RailsAiGate::Approval.pending.first
approval.approve!(by: current_user, note: "Verified with customer")
approval.reject!(by: current_user, note: "Duplicate request")   # the model reads the note
```

An approval is good for one call with exactly the arguments that were approved. The policy runs again before the tool
does, so an approval never overrides a rule that says no by then.

Say who may approve, and how to reach them. Nobody may until you do. Check the **account** as well as the role, or a
lead at one customer can approve refunds at another:

```ruby
# config/initializers/rails_ai_gate.rb
RailsAiGate.configure do |config|
  config.authorize_approver = lambda do |person, approval|
    person.account_id == approval.actor&.account_id && person.role == approval.approver_role
  end
  config.resume_job = "ResumeAgentJob"
end

RailsAiGate.on_approval_requested do |approval|
  ApprovalMailer.with(approval:).requested.deliver_later
end
```

That check guards the decision, not your inbox. Scope the list too:

```ruby
RailsAiGate::Approval.pending.requested_by(current_account.users)
```

`ResumeAgentJob` comes with the install generator and carries the chat on after a decision. RubyLLM does not store a
chat's tools, so the job loads the chat through its agent, which brings them back. If the approved tool is missing
anyway, `RailsAiGate.resume` raises instead of losing the call. To carry on in another process, the chat must be an
`acts_as_chat` record.

### What `expires_in` covers

It is the deadline **to decide**, not to run. After it, nobody can approve the call and the model hears that the
approval expired. A call approved in time may still run later, for example when the queue was down. If that matters,
check it in a rule, such as `deny! "too old" if order.placed_at < 30.days.ago`, because rules run again right before
the tool does.

Run `bin/rails rails_ai_gate:expire` on a schedule, so that chats hear about approvals nobody decided.

## One call, one run

An approval says that a call may run. An **execution** records that it did, in a table of its own:

| The call | What happens when it arrives again |
| --- | --- |
| has not started | It starts. A unique index lets one process do so. |
| paused, because the tool asked a question | It resumes, in one process. |
| started and never reported back, as after a crash | Denied. Nobody can tell how far it got. |
| finished or failed | Denied. A new try needs a new call, and a new approval if a rule asks for one. |

So the gem starts a call **at most once**. It cannot make the call itself safe: a tool can time out after the money
has moved, and a tool that pauses runs from the top when it resumes. Tools that move money or change records therefore
need an idempotency key. Declare them with `side_effects: true`, and take the call's id:

```ruby
class IssueRefund < RubyLLM::Tool
  def execute(order_id:, amount_cents:, tool_call:)
    Payments.refund(order_id, amount_cents, idempotency_key: tool_call.id)
  end
end
```

`guard` refuses such a tool if it does not take `tool_call:`. It cannot check that the tool uses the id, so test that.


## Without a framework

```ruby
key = "refund-request-#{request.id}"

RailsAiGate.perform!(tool: :issue_refund, args: { order_id: 4471, amount_cents: 120_00 }, actor: current_user,
                     call_id: key) do
  Payments.refund(4471, 120_00, idempotency_key: key)
end
```

This runs the block and returns its value, or raises `RailsAiGate::Denied` or `RailsAiGate::ApprovalRequired` (with
`#approval`). Call it again with the same arguments once the approval is there.

`call_id` is an id that is unique to this one call. Tools with `side_effects: true` are denied without it. Other tools
may leave it out, and then each time counts as a new call.

`RailsAiGate.check!` only answers, and counts an allowed call as started. `RailsAiGate.authorize` does the same, but
returns a result instead of raising.

Call these outside your own transactions. If one rolls back, the decision that was logged inside it is lost too.

## Audit log

```ruby
RailsAiGate::Decision.for(chat).in_order.each do |d|
  puts "#{d.created_at} #{d.tool} #{d.outcome} via #{d.policy}##{d.rule} for #{d.actor_label}"
end

RailsAiGate::Decision.verify_chain!   # raises RailsAiGate::ChainBroken if a row was edited or deleted
```

Each row holds the hash of the row before it, and database triggers refuse updates and deletes.

- Arguments that match `config.filter_parameters` or `config.redact` are hidden before they are written. Approvers see
  them hidden too. Reasons and notes are stored as you write them.
- `db/schema.rb` does not keep triggers. Run `bin/rails rails_ai_gate:install_triggers` after `db:schema:load`, or use
  `config.active_record.schema_format = :sql`.
- Someone with full write access to the database could remove the triggers and rebuild the whole chain. To notice that
  too, store `RailsAiGate::Decision.head` somewhere else now and then, and pass it to `verify_chain!(anchor: head)`.
- Writers take turns at the end of the chain, so the log costs one short lock per decision.

The log supports record-keeping and human oversight, which rules such as the EU AI Act ask for in some systems. It does
not make a system compliant by itself.

## Test your policies

```ruby
# spec/rails_helper.rb
require "rails_ai_gate/rspec"

expect(RefundPolicy).to permit_tool(:issue_refund).with(order_id: 1, amount_cents: 10_00).for(user)
expect(RefundPolicy).to require_approval_for(:issue_refund).with(order_id: 1, amount_cents: 900_00).for(user)
expect(RefundPolicy).to deny_tool(:issue_refund).with(order_id: 2, amount_cents: 10_00).for(user).by_rule(:own_account)
```

For Minitest, `require "rails_ai_gate/minitest"`, include `RailsAiGate::Assertions` and use `assert_tool_permitted`,
`assert_approval_required` and `assert_tool_denied`.

## What it does not cover

- **Parallel tool calls on SQLite with Rails 7.2.** Rails 7.2 freezes the whole process while one thread waits for
  SQLite, so calls that run in threads can fail with "database is locked". Use Rails 8.0+ or PostgreSQL for those.
- **Tools the provider runs**, such as web search. Your app never sees those calls, so `guard` refuses a chat that has
  them unless you pass `allow_provider_tools: true`.
- **Pausing MCP tools.** Policies can allow or deny them. A rule that asks for approval blocks the call instead.
- **RubyLLM's built-in tools**, such as `run_code` and its file tools, need a policy like any other.
- It does not detect prompt injection or check what the model writes. It limits what a fooled model can do.

## Next

A Turbo inbox for approvals, adapters for ActiveAgent, Mistri, Raix and langchainrb, then rate limits and budgets.
See [CONTRIBUTING.md](CONTRIBUTING.md) if you want to help.

## License

[MIT](LICENSE)

---

The Rails trademarks are the intellectual property of David Heinemeier Hansson, and exclusively licensed to the Rails
Foundation. Uses of 'Rails' and 'Ruby on Rails' in this project are for identification purposes only and do not imply
an endorsement by or affiliation with Rails, the trademark owner, or the Rails Foundation.

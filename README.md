# agent_gate

**Pundit for AI agents.** Every tool call is allowed, sent to a person for approval or blocked, by a rule you can name.

Your Rails agent can issue refunds, email customers and change records. Between a prompt injection and a real side
effect there is often only "the model decided". agent_gate puts your own rules there, and writes down every decision
in your own database.

```ruby
class RefundPolicy < ApplicationAgentPolicy
  tool :issue_refund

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

## Install

agent_gate is not on RubyGems yet. Until the first release, install it from GitHub:

```ruby
gem "agent_gate", github: "Kevspecial/agent_gate"
```

```bash
bin/rails g agent_gate:install                       # migration, initializer, base policy, resume job
bin/rails g agent_gate:policy Refund issue_refund    # app/agent_policies/refund_policy.rb
bin/rails db:migrate
```

Needs Ruby 3.2+, Rails 7.2+, and PostgreSQL or SQLite. The RubyLLM adapter needs RubyLLM 2.3+.

## Guard a RubyLLM chat

```ruby
chat = Chat.create!.with_tools(IssueRefund, LookupOrder)
AgentGate.guard(chat, actor: current_user)

chat.ask "I want a refund for order 4471"
```

- **Allowed** calls run as usual.
- **Denied** calls do not run. The model gets the rule and the reason, so it can explain instead of crashing.
- Calls that **need approval** pause the chat until someone decides.

This also works with a plain `RubyLLM.chat` or an agent. Pass `session: ticket` to file the decisions under a record
of your own.

RubyLLM can pause a tool for approval by itself. agent_gate adds the rules that decide when to, who may approve, and
the record of what happened.

## Approvals

```ruby
approval = AgentGate::Approval.pending.first
approval.approve!(by: current_user, note: "Verified with customer")
approval.reject!(by: current_user, note: "Duplicate request")   # the model reads the note
```

An approval is good for one call with exactly the arguments that were approved. The policy runs again before the tool
does, so an approval never overrides a rule that says no by then.

Say who may approve, and how to reach them:

```ruby
# config/initializers/agent_gate.rb
AgentGate.configure do |config|
  config.authorize_approver = ->(user, approval) { user.role == approval.approver_role }
  config.resume_job = "ResumeAgentJob"
end

AgentGate.on_approval_requested do |approval|
  ApprovalMailer.with(approval:).requested.deliver_later
end
```

`ResumeAgentJob` comes with the install generator and carries the chat on after a decision. RubyLLM does not store a
chat's tools, so add yours there. To carry on in another process, the chat must be an `acts_as_chat` record.

Run `bin/rails agent_gate:expire` on a schedule, so that chats hear about approvals nobody decided.

## Without a framework

```ruby
AgentGate.check!(tool: :issue_refund, args: { order_id: 4471, amount_cents: 120_00 }, actor: current_user)
# => :allowed, or raises AgentGate::Denied or AgentGate::ApprovalRequired (with #approval)
```

Call it again with the same arguments once the approval is there. Pass `call_id:`, an id unique to this call, to make
a rejection final for it. `AgentGate.authorize` takes the same arguments and returns a result instead of raising.

Call these outside your own transactions. If one rolls back, the decision that was logged inside it is lost too.

## Audit log

```ruby
AgentGate::Decision.for(chat).in_order.each do |d|
  puts "#{d.created_at} #{d.tool} #{d.outcome} via #{d.policy}##{d.rule} for #{d.actor_label}"
end

AgentGate::Decision.verify_chain!   # raises AgentGate::ChainBroken if a row was edited or deleted
```

Each row holds the hash of the row before it, and database triggers refuse updates and deletes.

- Arguments that match `config.filter_parameters` or `config.redact` are hidden before they are written. Approvers see
  them hidden too. Reasons and notes are stored as you write them.
- `db/schema.rb` does not keep triggers. Run `bin/rails agent_gate:install_triggers` after `db:schema:load`, or use
  `config.active_record.schema_format = :sql`.
- Someone with full write access to the database could remove the triggers and rebuild the whole chain. To notice that
  too, store `AgentGate::Decision.head` somewhere else now and then, and pass it to `verify_chain!(anchor: head)`.
- Writers take turns at the end of the chain, so the log costs one short lock per decision.

The log supports record-keeping and human oversight, which rules such as the EU AI Act ask for in some systems. It does
not make a system compliant by itself.

## Test your policies

```ruby
# spec/rails_helper.rb
require "agent_gate/rspec"

expect(RefundPolicy).to permit_tool(:issue_refund).with(order_id: 1, amount_cents: 10_00).for(user)
expect(RefundPolicy).to require_approval_for(:issue_refund).with(order_id: 1, amount_cents: 900_00).for(user)
expect(RefundPolicy).to deny_tool(:issue_refund).with(order_id: 2, amount_cents: 10_00).for(user).by_rule(:own_account)
```

For Minitest, `require "agent_gate/minitest"`, include `AgentGate::Assertions` and use `assert_tool_permitted`,
`assert_approval_required` and `assert_tool_denied`.

## What it does not cover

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

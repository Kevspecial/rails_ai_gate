# Approvals

A rule asks for a person with `require_approval!`:

```ruby
rule :large_refund do
  require_approval! from: :support_lead, expires_in: 4.hours
end
```

## Say who may approve

Nobody may approve or reject until you set `config.authorize_approver`. Check the **account** as well as the role, or a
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

## Decide

```ruby
approval = RailsAiGate::Approval.pending.first
approval.approve!(by: current_user, note: "Verified with customer")
# or
approval.reject!(by: current_user, note: "Duplicate request")   # the model reads the note
```

An approval is good for one call with exactly the arguments that were approved. The policy runs again before the tool
does, so an approval never overrides a rule that says no by then.

## Resume the chat

`ResumeAgentJob` comes with the install generator and carries the chat on after a decision. RubyLLM does not store a
chat's tools, so the job loads the chat through its agent, which brings them back. If the approved tool is missing
anyway, `RailsAiGate.resume` raises instead of losing the call. To carry on in another process, the chat must be an
`acts_as_chat` record.

The generator's `--agent SupportAgent` names that agent. Without it, add the line that loads your chat to
`app/jobs/resume_agent_job.rb` and turn on `config.resume_job`.

RubyLLM can pause a tool for approval by itself. rails_ai_gate adds the rules that decide when to, who may approve, and
the record of what happened.

## What `expires_in` covers

It is the deadline **to decide**, not to run. After it, nobody can approve the call and the model hears that the
approval expired. A call approved in time may still run later, for example when the queue was down. If that matters,
check it in a rule, such as `deny! "too old" if order.placed_at < 30.days.ago`, because rules run again right before
the tool does.

Run `bin/rails rails_ai_gate:expire` on a schedule, so that chats hear about approvals nobody decided.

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

# Execution

An approval says that a call may run. An **execution** records that it started and how it ended, in a table of its own.

## Plain Ruby

Use `perform!`. It decides, runs the block and records how the block ended:

```ruby
key = "refund-request-#{request.id}"

RailsAiGate.perform!(tool: :issue_refund, args: { order_id: 4471, amount_cents: 120_00 }, actor: current_user,
                     call_id: key) do
  Payments.refund(4471, 120_00, idempotency_key: key)
end
```

It returns the block's value, or raises `RailsAiGate::Denied` or `RailsAiGate::ApprovalRequired` (with `#approval`).
Call it again with the same arguments once the approval is there.

`call_id` is an id that is unique to this one call. Tools with `side_effects: true` are denied without it. Other tools
may leave it out, and then each time counts as a new call.

### `check!` and `authorize` are not dry runs

Both decide without running anything, but an allowed call can **claim its execution**: it counts as started, and a
later `perform!` with the same `call_id` is denied. They also write to the audit log and can open an approval. Use them
only if you run the tool yourself right after:

- `RailsAiGate.check!` returns `:allowed`, or raises like `perform!`.
- `RailsAiGate.authorize` returns a result instead of raising.

Neither learns how your code ended, so the execution stays `started`. To try a policy without side effects, use the
[test matchers](approvals.md#test-your-policies).

Call all three outside your own transactions. If one rolls back, the decision that was logged inside it is lost too.

## RubyLLM

`RailsAiGate.guard(chat, actor: current_user)` does the same for every local tool call of a `RubyLLM.chat`, an agent or
an `acts_as_chat` record. Pass `session: ticket` to file the decisions under a record of your own.

## What each status means

The gem sees the tool start and stop. It does not see the payment provider, the mail server or any other system the
tool talks to.

| Status | What it means | What it does not mean | If the call arrives again |
| --- | --- | --- | --- |
| `started` | The tool began and has not reported back, for example after a crash. | That nothing happened. | Denied. Nobody can tell how far it got. |
| `paused` | The tool asked a question or left work in the background. | | It resumes, in one process. |
| `finished` | The tool returned without raising. | **That the refund or other external action succeeded.** | Denied. |
| `failed` | The tool raised an error. | That nothing happened: the money may have moved before the error. | Denied. |

A tool that catches a declined refund and returns `"declined"` is `finished`. So is one that only queued the refund.
Record the outcome yourself, for example on your `Refund` record, and check it with the provider. If the tool should
count as `failed`, let it raise.

After a denial, a new try needs a new call, and a new approval if a rule asks for one.

## Idempotency keys

The gem starts a call **at most once**. It cannot make the call itself safe: a tool can time out after the money has
moved, and a tool that pauses runs from the top when it resumes. **The tool itself must use an idempotency key** when
it moves money or changes records. Declare it in the policy with `tool :issue_refund, side_effects: true`, and pass the
call's id on:

```ruby
class IssueRefund < RubyLLM::Tool
  def execute(order_id:, amount_cents:, tool_call:)
    Payments.refund(order_id, amount_cents, idempotency_key: tool_call.id)
  end
end
```

`guard` refuses such a tool if it does not take `tool_call:`. It cannot check that the tool uses the id, so test that.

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

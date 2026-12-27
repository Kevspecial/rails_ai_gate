# What the worker left behind.
refund = Refund.sole
chat = Chat.sole
approval = RailsAiGate::Approval.sole
puts "process #{refund.process_id} (the worker) refunded #{refund.amount_cents} cents"
puts "the model said: #{chat.messages.last.content}"

# The approval is there, but the call it was for has already run.
begin
  RailsAiGate.perform!(tool: approval.tool, args: approval.args, actor: approval.actor, session: chat,
                       call_id: approval.call_id) { abort "the refund ran twice" }
rescue RailsAiGate::Denied => e
  puts "running it again: #{e.message}"
end

puts "", "Decision trail"
RailsAiGate::Decision.in_order.each do |decision|
  puts [decision.sequence.to_s, decision.outcome.ljust(18), "#{decision.policy}##{decision.rule}",
        "asked by #{decision.actor_label}", decision.approver_label&.prepend("approved by "),
        decision.reason].compact_blank.join("  ")
end
puts "The chain of #{RailsAiGate::Decision.verify_chain!} rows is intact."

expected = %w[approval_requested approval_granted allowed finished denied]
actual = RailsAiGate::Decision.in_order.pluck(:outcome)
abort "expected #{expected}, got #{actual}" unless actual == expected

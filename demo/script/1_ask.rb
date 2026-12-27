# A customer asks for a refund that is too large for the agent to give alone.
acme = Account.create!(name: "Acme")
globex = Account.create!(name: "Globex")
agent_user = acme.users.create!(role: "support_agent")
acme.users.create!(role: "support_lead")
globex.users.create!(role: "support_lead")
order = acme.orders.create!

model = Object.new.extend(RubyLLM::TestHelper)
model.stub_replies model.tool_call(:issue_refund, order_id: order.id, amount_cents: 900_00)
chat = SupportAgent.create!
RailsAiGate.guard(chat, actor: agent_user)
chat.ask "Please refund my order"

approval = RailsAiGate::Approval.pending.sole
puts "process #{Process.pid}: the model called #{approval.tool} with #{approval.args}"
puts "process #{Process.pid}: paused, #{approval.policy}##{approval.rule} wants a #{approval.approver_role}"
puts "refunds so far: #{Refund.count}"

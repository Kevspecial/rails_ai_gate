# Another process, as when a lead clicks Approve in the browser.
approval = RailsAiGate::Approval.pending.sole
acme, globex = Account.order(:id).map { |account| account.users.find_by!(role: "support_lead") }

begin
  approval.approve!(by: globex)
  abort "a lead of another account could approve"
rescue RailsAiGate::NotAuthorized => e
  puts "process #{Process.pid}: Globex lead: #{e.message}"
end

approval.approve!(by: acme, note: "Verified with customer")
puts "process #{Process.pid}: Acme lead: approved"
puts "refunds so far: #{Refund.count}, jobs waiting: #{SolidQueue::Job.where(finished_at: nil).count}"

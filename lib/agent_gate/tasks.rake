# frozen_string_literal: true

namespace :agent_gate do
  desc "Check that no audit row was edited or deleted"
  task verify: :environment do
    puts "#{AgentGate::Decision.verify_chain!} decisions verified. Head: #{AgentGate::Decision.head.to_json}"
  rescue AgentGate::ChainBroken => e
    abort "The audit log was tampered with: #{e.message}"
  end

  desc "Close approvals whose time is up"
  task expire: :environment do
    puts "#{AgentGate::Approval.expire_overdue!} approvals expired"
  end

  desc "Install the triggers that keep the audit log append-only (needed after db:schema:load)"
  task install_triggers: :environment do
    puts AgentGate::Triggers.install ? "Triggers installed" : "This database has no trigger support in agent_gate"
  end
end

# frozen_string_literal: true

namespace :rails_ai_gate do
  desc "Check that no audit row was edited or deleted"
  task verify: :environment do
    puts "#{RailsAiGate::Decision.verify_chain!} decisions verified. Head: #{RailsAiGate::Decision.head.to_json}"
  rescue RailsAiGate::ChainBroken => e
    abort "The audit log was tampered with: #{e.message}"
  end

  desc "Close approvals whose time is up"
  task expire: :environment do
    puts "#{RailsAiGate::Approval.expire_overdue!} approvals expired"
  end

  desc "Install the triggers that keep the audit log append-only (needed after db:schema:load)"
  task install_triggers: :environment do
    puts RailsAiGate::Triggers.install ? "Triggers installed" : "This database has no trigger support in rails_ai_gate"
  end
end

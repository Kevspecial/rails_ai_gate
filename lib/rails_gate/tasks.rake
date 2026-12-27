# frozen_string_literal: true

namespace :rails_gate do
  desc "Check that no audit row was edited or deleted"
  task verify: :environment do
    puts "#{RailsGate::Decision.verify_chain!} decisions verified. Head: #{RailsGate::Decision.head.to_json}"
  rescue RailsGate::ChainBroken => e
    abort "The audit log was tampered with: #{e.message}"
  end

  desc "Close approvals whose time is up"
  task expire: :environment do
    puts "#{RailsGate::Approval.expire_overdue!} approvals expired"
  end

  desc "Install the triggers that keep the audit log append-only (needed after db:schema:load)"
  task install_triggers: :environment do
    puts RailsGate::Triggers.install ? "Triggers installed" : "This database has no trigger support in rails_gate"
  end
end

# frozen_string_literal: true

require "erb"
require "tmpdir"

# Builds the tables from the migration the install generator ships. Uses
# SQLite unless DATABASE_URL names another database.
module TestDatabase
  TEMPLATE = File.expand_path("../../lib/generators/agent_gate/install/templates/migration.rb.tt", __dir__)
  SQLITE = File.join(Dir.mktmpdir("agent_gate"), "test.sqlite3")

  def self.prepare
    ActiveRecord::Base.establish_connection(ENV["DATABASE_URL"].presence || { adapter: "sqlite3", database: SQLITE,
                                                                              timeout: 5000, pool: 10 })
    ActiveRecord::Migration.verbose = false
    connection = ActiveRecord::Base.connection
    connection.tables.each { |table| connection.drop_table(table, force: :cascade) }

    migration_version = "[#{ActiveRecord::VERSION::STRING.to_f}]"
    Object.class_eval(ERB.new(File.read(TEMPLATE)).result(binding))
    CreateAgentGateTables.new.migrate(:up)
    connection.create_table(:users) { |t| t.string :role }
    connection.create_table(:orders) { |t| t.integer :user_id }
    connection.create_table(:tickets)
  end

  # The triggers refuse a clean-up, so they step aside for it.
  def self.clean
    AgentGate::Triggers.remove
    [AgentGate::Decision, AgentGate::Approval, AgentGate::ChainHead, User, Order, Ticket].each do |model|
      model.connection.execute("DELETE FROM #{model.table_name}")
    end
    AgentGate::Triggers.install
  end

  # Changes the audit log behind the gem's back.
  def self.tamper(sql)
    AgentGate::Triggers.remove
    ActiveRecord::Base.connection.execute(sql)
  end
end

TestDatabase.prepare

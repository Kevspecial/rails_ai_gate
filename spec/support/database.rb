# frozen_string_literal: true

require "erb"
require "tmpdir"

# Builds the tables from the migration the install generator ships. Uses
# SQLite unless DATABASE_URL names another database.
module TestDatabase
  TEMPLATE = File.expand_path("../../lib/generators/rails_ai_gate/install/templates/migration.rb.tt", __dir__)
  SQLITE = File.join(Dir.mktmpdir("rails_ai_gate"), "test.sqlite3")

  # Rails 7.2 waits for SQLite's lock without letting other threads run, so
  # threads of one process cannot take turns. Rails 8 waits like this.
  module YieldingWait
    def configure_connection
      super
      @raw_connection.busy_handler_timeout = 5000
    end
  end

  def self.prepare
    if ActiveRecord.version < Gem::Version.new("8.0") && !ENV["DATABASE_URL"]
      require "active_record/connection_adapters/sqlite3_adapter"
      ActiveRecord::ConnectionAdapters::SQLite3Adapter.prepend(YieldingWait)
    end
    ActiveRecord::Base.establish_connection(ENV["DATABASE_URL"] || { adapter: "sqlite3", database: SQLITE,
                                                                     timeout: 5000, pool: 10 })
    ActiveRecord::Migration.verbose = false
    connection = ActiveRecord::Base.connection
    connection.tables.each { |table| connection.drop_table(table, force: :cascade) }

    migration_version = "[#{ActiveRecord::VERSION::STRING.to_f}]"
    Object.class_eval(ERB.new(File.read(TEMPLATE)).result(binding))
    CreateRailsAiGateTables.new.migrate(:up)
    connection.create_table(:users) do |t|
      t.string :role
      t.integer :account_id
    end
    connection.create_table(:orders) { |t| t.integer :user_id }
    connection.create_table(:tickets)
  end

  # The triggers refuse a clean-up, so they step aside for it.
  def self.clean
    RailsAiGate::Triggers.remove
    [RailsAiGate::Decision, RailsAiGate::Approval, RailsAiGate::Execution, RailsAiGate::ChainHead, User, Order,
     Ticket].each do |model|
      model.connection.execute("DELETE FROM #{model.table_name}")
    end
    RailsAiGate::Triggers.install
  end

  # Changes the audit log behind the gem's back.
  def self.tamper(sql)
    RailsAiGate::Triggers.remove
    ActiveRecord::Base.connection.execute(sql)
  end
end

TestDatabase.prepare

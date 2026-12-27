# frozen_string_literal: true

require "rails/generators/active_record"

module AgentGate
  module Generators
    class InstallGenerator < Rails::Generators::Base
      include ActiveRecord::Generators::Migration

      source_root File.expand_path("templates", __dir__)

      desc "Adds the agent_gate tables, initializer, base policy and resume job."

      def copy_files
        migration_template "migration.rb.tt", File.join(db_migrate_path, "create_agent_gate_tables.rb")
        template "initializer.rb.tt", "config/initializers/agent_gate.rb"
        template "application_agent_policy.rb.tt", "app/agent_policies/application_agent_policy.rb"
        template "resume_agent_job.rb.tt", "app/jobs/resume_agent_job.rb"
      end

      private

      def migration_version
        "[#{ActiveRecord::VERSION::STRING.to_f}]"
      end
    end
  end
end

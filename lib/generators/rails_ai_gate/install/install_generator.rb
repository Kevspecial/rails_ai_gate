# frozen_string_literal: true

require "rails/generators/active_record"

module RailsAiGate
  module Generators
    class InstallGenerator < Rails::Generators::Base
      include ActiveRecord::Generators::Migration

      source_root File.expand_path("templates", __dir__)

      desc "Adds the rails_ai_gate tables, initializer, base policy and resume job."

      class_option :agent, type: :string, banner: "SupportAgent",
                           desc: "The RubyLLM agent whose chats the resume job carries on"

      def copy_files
        migration_template "migration.rb.tt", File.join(db_migrate_path, "create_rails_ai_gate_tables.rb")
        template "initializer.rb.tt", "config/initializers/rails_ai_gate.rb"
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

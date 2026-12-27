# frozen_string_literal: true

require "rails/generators/named_base"

module RailsAiGate
  module Generators
    class PolicyGenerator < Rails::Generators::NamedBase
      source_root File.expand_path("templates", __dir__)

      argument :tools, type: :array, default: [], banner: "tool tool"

      desc "Creates a policy, as in: bin/rails g rails_ai_gate:policy Refund issue_refund"

      check_class_collision suffix: "Policy"

      def create_policy
        template "policy.rb.tt", File.join("app/agent_policies", class_path, "#{file_name}_policy.rb")
      end

      private

      def file_name
        super.delete_suffix("_policy")
      end

      def tool_names
        (tools.presence || [file_name]).map { |tool| ":#{tool}" }.join(", ")
      end
    end
  end
end

# frozen_string_literal: true

require "active_job"
require "rails_ai_gate"
require "rails_ai_gate/rspec"
require "ruby_llm"
require "ruby_llm/test_helper"
require_relative "support/database"
require_relative "support/shop"

RSpec.configure do |config|
  config.include RubyLLM::TestHelper
  config.disable_monkey_patching!
  config.order = :random

  config.before do
    TestDatabase.clean
    RailsAiGate.reset_config!
    RailsAiGate.config.fingerprint_key = "test key"
    RailsAiGate.config.authorize_approver = lambda do |person, approval|
      person.is_a?(User) && person.account_id == approval.actor.account_id && person.role == approval.approver_role
    end
    IssueRefund.runs.clear
  end
end

RubyLLM.configure { |config| config.openai_api_key = "test" }

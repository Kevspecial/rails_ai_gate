# frozen_string_literal: true

require "active_job"
require "agent_gate"
require "agent_gate/rspec"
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
    AgentGate.reset_config!
    AgentGate.config.fingerprint_key = "test key"
    IssueRefund.runs.clear
  end
end

RubyLLM.configure { |config| config.openai_api_key = "test" }

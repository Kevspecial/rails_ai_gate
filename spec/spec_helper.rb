# frozen_string_literal: true

require "active_job"
require "rails_gate"
require "rails_gate/rspec"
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
    RailsGate.reset_config!
    RailsGate.config.fingerprint_key = "test key"
    IssueRefund.runs.clear
  end
end

RubyLLM.configure { |config| config.openai_api_key = "test" }

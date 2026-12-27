# Stands in for a real model, so the demo needs no API key. Every process
# answers with this text unless it scripts something else.
require "ruby_llm/test_helper"

RubyLLM.configure do |config|
  config.openai_api_key = "not needed"
  config.log_level = Logger::ERROR # it warns that it does not know this model
end
Object.new.extend(RubyLLM::TestHelper).stub_replies("Your refund for order 1 is on its way.")

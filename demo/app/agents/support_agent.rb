class SupportAgent < RubyLLM::Agent
  chat_class Chat
  model "scripted-model", provider: :openai, assume_model_exists: true
  instructions "You help customers with their orders."
  tools IssueRefund
end

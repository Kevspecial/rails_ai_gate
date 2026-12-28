# frozen_string_literal: true

require "active_support"
require "active_support/core_ext"
require "active_record"

require_relative "rails_ai_gate/version"
require_relative "rails_ai_gate/errors"
require_relative "rails_ai_gate/configuration"
require_relative "rails_ai_gate/canonical_json"
require_relative "rails_ai_gate/reference"
require_relative "rails_ai_gate/verdict"
require_relative "rails_ai_gate/registry"
require_relative "rails_ai_gate/policy"
require_relative "rails_ai_gate/authorizer"

# Pundit for AI agents: every tool call is allowed, sent for approval or
# blocked by a rule you can name.
module RailsAiGate
  autoload :Record, "rails_ai_gate/record"
  autoload :Decision, "rails_ai_gate/decision"
  autoload :ChainHead, "rails_ai_gate/chain_head"
  autoload :Approval, "rails_ai_gate/approval"
  autoload :Execution, "rails_ai_gate/execution"
  autoload :Triggers, "rails_ai_gate/triggers"

  module Adapters
    autoload :RubyLLM, "rails_ai_gate/adapters/ruby_llm"
  end

  class << self
    def config
      @config ||= Configuration.new
    end

    def configure
      yield config
    end

    def reset_config!
      @config = nil
    end

    def registry
      @registry ||= Registry.new
    end

    # Decides a tool call, records the decision and returns a Result. Never
    # raises for a refusal. Prefer perform!, which also records how the call
    # ended.
    #
    # This is not a dry run: an allowed call can claim its execution, and
    # then counts as started. It can also open an approval.
    #
    # +call_id+ is an id that is unique to this one call. With it, the call
    # is allowed to start once, and a rejection is final. Without it, asking
    # again counts as a new call. Tools with side effects need one.
    def authorize(tool:, args: {}, actor: nil, session: nil, call_id: nil, model: nil)
      Authorizer.new(tool:, args:, actor:, session:, call_id:, model:).call
    end

    # Like authorize, but returns :allowed or raises Denied or
    # ApprovalRequired. Not a dry run either: asking again with the +call_id+
    # of an allowed call is denied.
    def check!(**call)
      authorize(**call).ensure_allowed!
      :allowed
    end

    # Runs the block if the call is allowed, records how it ended and returns
    # what the block returns. Raises Denied or ApprovalRequired otherwise.
    # The block still needs an idempotency key of its own, as it can fail
    # after the money has moved.
    #
    #   RailsAiGate.perform!(tool: :issue_refund, args:, actor: user, call_id: "refund-4471") do
    #     Refunds.issue!(4471, idempotency_key: "refund-4471")
    #   end
    def perform!(**call, &)
      authorize(**call).ensure_allowed!.track(&)
    end

    # Puts every local tool call of a RubyLLM chat, agent or acts_as_chat
    # record behind your policies. Returns the chat.
    def guard(chat, actor:, session: nil, allow_provider_tools: false)
      Adapters::RubyLLM.guard(chat, actor:, session:, allow_provider_tools:)
    end

    # Guards a chat that was loaded again after +approval+ was decided, and
    # carries it on. Give the chat its tools first. Raises when the tool that
    # was approved is missing, instead of losing the call.
    def resume(chat, approval, allow_provider_tools: false)
      Adapters::RubyLLM.resume(chat, approval, allow_provider_tools:)
    end

    # Called with each new RailsAiGate::Approval once it is committed.
    def on_approval_requested(&block)
      config.approval_requested_hooks << block
    end
  end
end

require_relative "rails_ai_gate/railtie" if defined?(Rails::Railtie)

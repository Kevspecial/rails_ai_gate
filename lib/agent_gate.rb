# frozen_string_literal: true

require "active_support"
require "active_support/core_ext"
require "active_record"

require_relative "agent_gate/version"
require_relative "agent_gate/errors"
require_relative "agent_gate/configuration"
require_relative "agent_gate/canonical_json"
require_relative "agent_gate/reference"
require_relative "agent_gate/verdict"
require_relative "agent_gate/registry"
require_relative "agent_gate/policy"
require_relative "agent_gate/authorizer"

# Pundit for AI agents: every tool call is allowed, sent for approval or
# blocked by a rule you can name.
module AgentGate
  autoload :Record, "agent_gate/record"
  autoload :Decision, "agent_gate/decision"
  autoload :ChainHead, "agent_gate/chain_head"
  autoload :Approval, "agent_gate/approval"
  autoload :Triggers, "agent_gate/triggers"

  module Adapters
    autoload :RubyLLM, "agent_gate/adapters/ruby_llm"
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

    # Decides a tool call, records the decision and returns a Result.
    # Never raises for a refusal; see check! for the raising version.
    #
    # Pass +call_id+, an id that is unique to this one call, to make a
    # rejection stick: asking again with the same id stays rejected, while
    # asking again without one opens a new approval.
    def authorize(tool:, args: {}, actor: nil, session: nil, call_id: nil, model: nil)
      Authorizer.new(tool:, args:, actor:, session:, call_id:, model:).call
    end

    # Returns :allowed, or raises Denied or ApprovalRequired.
    def check!(**call)
      result = authorize(**call)
      case result.outcome
      when :allowed then :allowed
      when :approval_required then raise ApprovalRequired, result
      else raise Denied, result
      end
    end

    # Puts every local tool call of a RubyLLM chat, agent or acts_as_chat
    # record behind your policies. Returns the chat.
    def guard(chat, actor:, session: nil, allow_provider_tools: false)
      Adapters::RubyLLM.guard(chat, actor:, session:, allow_provider_tools:)
    end

    # Called with each new AgentGate::Approval once it is committed.
    def on_approval_requested(&block)
      config.approval_requested_hooks << block
    end
  end
end

require_relative "agent_gate/railtie" if defined?(Rails::Railtie)

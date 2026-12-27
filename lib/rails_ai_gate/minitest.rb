# frozen_string_literal: true

require "rails_ai_gate"
require "rails_ai_gate/matching"

module RailsAiGate
  # require "rails_ai_gate/minitest" and include this in your test case:
  #
  #   assert_tool_permitted RefundPolicy, :issue_refund, with: { amount_cents: 10_00 }, actor: user
  #   assert_approval_required RefundPolicy, :issue_refund, with: { amount_cents: 900_00 }, from: :support_lead
  #   assert_tool_denied RefundPolicy, :issue_refund, with: { order_id: 7 }, actor: user, by_rule: :own_account
  module Assertions
    def assert_tool_permitted(policy, tool, **)
      assert_rails_ai_gate(:allowed, policy, tool, **)
    end

    def assert_tool_denied(policy, tool, **)
      assert_rails_ai_gate(:denied, policy, tool, **)
    end

    def assert_approval_required(policy, tool, **)
      assert_rails_ai_gate(:approval_required, policy, tool, **)
    end

    private

    def assert_rails_ai_gate(outcome, policy, tool, with: {}, actor: nil, session: nil, by_rule: nil, from: nil)
      expectation = Expectation.new(outcome, tool)
      expectation.args = with
      expectation.actor = actor
      expectation.session = session
      expectation.rule = by_rule
      expectation.role = from
      assert expectation.met_by?(policy), -> { expectation.failure_message }
    end
  end
end

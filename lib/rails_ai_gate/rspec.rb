# frozen_string_literal: true

require "rails_ai_gate"
require "rails_ai_gate/matching"
require "rspec/expectations"

module RailsAiGate
  # require "rails_ai_gate/rspec", then:
  #
  #   expect(RefundPolicy).to permit_tool(:issue_refund).with(amount_cents: 10_00).for(user)
  #   expect(RefundPolicy).to require_approval_for(:issue_refund).with(amount_cents: 900_00).from(:support_lead)
  #   expect(RefundPolicy).to deny_tool(:issue_refund).with(order_id: 7).for(user).by_rule(:own_account)
  module Matchers
    class PolicyMatcher
      delegate :description, :failure_message, to: :@expectation

      def initialize(outcome, tool)
        @expectation = Expectation.new(outcome, tool)
      end

      def with(**args) = tap { @expectation.args = args }
      def for(actor) = tap { @expectation.actor = actor }
      def in_session(session) = tap { @expectation.session = session }
      def by_rule(rule) = tap { @expectation.rule = rule }
      def from(role) = tap { @expectation.role = role }

      def matches?(policy) = @expectation.met_by?(policy)
      def failure_message_when_negated = @expectation.failure_message(negated: true)
    end

    def permit_tool(tool) = PolicyMatcher.new(:allowed, tool)
    def deny_tool(tool) = PolicyMatcher.new(:denied, tool)
    def require_approval_for(tool) = PolicyMatcher.new(:approval_required, tool)
  end
end

RSpec.configure { |config| config.include RailsAiGate::Matchers } if defined?(RSpec.configure)

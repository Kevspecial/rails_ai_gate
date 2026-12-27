# frozen_string_literal: true

module RailsAiGate
  # Asks a policy about a call and says what it expected. Shared by the
  # RSpec matchers and the Minitest assertions.
  class Expectation # :nodoc:
    PHRASES = { allowed: "permit", denied: "deny", approval_required: "require approval for" }.freeze

    attr_accessor :args, :actor, :session, :rule, :role

    def initialize(outcome, tool)
      @outcome = outcome
      @tool = tool
      @args = {}
    end

    def met_by?(policy)
      @policy = policy
      @verdict = policy.evaluate(tool: @tool, args:, actor:, session:)
      @verdict.outcome == @outcome &&
        (rule.nil? || @verdict.rule == rule.to_s) &&
        (role.nil? || @verdict.approver_role == role.to_s)
    end

    def description
      text = "#{PHRASES.fetch(@outcome)} #{@tool}"
      text += " with #{args.inspect}" if args.any?
      text += " by rule #{rule}" if rule
      text += " from #{role}" if role
      text
    end

    def failure_message(negated: false)
      got = "#{@verdict.outcome} by #{@verdict.rule ? "rule #{@verdict.rule}" : 'no rule'}"
      got += " from #{@verdict.approver_role}" if @verdict.approver_role
      got += " (#{@verdict.reason})" if @verdict.reason
      "expected #{@policy} #{'not ' if negated}to #{description}, but the call was #{got}"
    end
  end
end

# frozen_string_literal: true

module AgentGate
  # What a policy says about a call, before anything is recorded.
  # +outcome+ is :allowed, :denied or :approval_required.
  Verdict = Data.define(:outcome, :policy, :rule, :reason, :approver_role, :expires_in) do
    def initialize(outcome:, policy: nil, rule: nil, reason: nil, approver_role: nil, expires_in: nil)
      super
    end

    def allowed? = outcome == :allowed
    def denied? = outcome == :denied
    def approval_required? = outcome == :approval_required
  end

  # What authorize returns: the decision that was made and recorded.
  Result = Data.define(:outcome, :tool, :policy, :rule, :reason, :approval) do
    def allowed? = outcome == :allowed
    def denied? = outcome == :denied
    def approval_required? = outcome == :approval_required

    # The rule that decided, as "RefundPolicy#over_limit".
    def source = [policy, rule].compact.join("#")

    def message
      text = approval_required? ? "#{tool} needs approval" : "#{tool} is not allowed"
      text += " (#{source})" if source.present?
      reason.present? ? "#{text}: #{reason}" : text
    end
  end
end

# frozen_string_literal: true

module RailsAiGate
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
  # +execution+ is the run it may start or carry on, if the call has an id or
  # an approval.
  Result = Data.define(:outcome, :tool, :policy, :rule, :reason, :approval, :execution, :decision) do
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

    def ensure_allowed!
      raise ApprovalRequired, self if approval_required?
      raise Denied, self if denied?

      self
    end

    # Runs the block and records how it ended. "finished" means that it
    # returned, not that a refund or other external action succeeded, and
    # "failed" that it raised, not that nothing happened. +paused+ tells from the
    # block's value whether the call will go on later.
    def track(paused: ->(_) { false })
      value = yield
      report(paused.call(value) ? "paused" : "finished")
      value
    rescue Exception # rubocop:disable Lint/RescueException
      report("failed")
      raise
    end

    private

    # By now the tool has run. Raising here would look like the tool failed
    # and invite a second try, so a failure to record it is only reported.
    def report(status)
      return unless execution

      Decision.connection_pool.with_connection do
        Decision.transaction do
          next unless execution.move("started", status, finished_at: (Time.current unless status == "paused"))

          Decision.append(outcome: status, **decision.call_columns)
        end
      end
    rescue StandardError => e
      RailsAiGate.config.report(e, execution_id: execution.id, status:)
    end
  end
end

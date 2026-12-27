# frozen_string_literal: true

require "openssl"

module AgentGate
  # Decides one tool call and records what was decided.
  class Authorizer
    attr_reader :tool

    def initialize(tool:, args: {}, actor: nil, session: nil, call_id: nil, model: nil)
      @tool = tool.to_s
      @args = args.to_h
      @actor = actor
      @session = session
      @call_id = call_id&.to_s
      @model = model
    end

    # The policy runs again each time, so an approval given an hour ago does
    # not help a call that a rule denies now.
    def call
      verdict = evaluate
      return record(verdict) unless verdict.approval_required?

      approval = open_approval(verdict)
      case approval.status
      when "pending" then result(verdict, approval:)
      when "approved" then use(approval, verdict)
      when "used" then reuse(approval, verdict)
      else
        reason = ["approval #{approval.status}", approval.note.presence].compact.join(": ")
        record(verdict.with(outcome: :denied, reason:), approval:)
      end
    end

    # Whether the call has to wait for a person now. Opens the approval if
    # there is none, and can be asked again and again.
    def waiting?
      verdict = evaluate
      verdict.approval_required? && open_approval(verdict).pending?
    end

    def evaluate
      policy = AgentGate.registry[tool]
      return Verdict.new(outcome: :denied, reason: "no policy covers this tool") unless policy

      policy.evaluate(tool:, args: @args, actor: @actor, session: @session)
    end

    private

    def open_approval(verdict)
      details = { policy: verdict.policy, rule: verdict.rule, reason: verdict.reason,
                  approver_role: verdict.approver_role, expires_at: verdict.expires_in&.from_now }
      Approval.open_for(fingerprint(verdict), stored_call.merge(details))
    end

    # An approval is good for one call, also when two processes try at once.
    def use(approval, verdict)
      Decision.transaction do
        next reuse(approval.reload, verdict) unless approval.use!

        record(verdict.with(outcome: :allowed), approval:)
      end
    end

    # A call that paused after it was approved carries on under its own id.
    # Without an id there is no telling it from a second call.
    def reuse(approval, verdict)
      return record(verdict.with(outcome: :allowed), approval:) if @call_id

      record(verdict.with(outcome: :denied, reason: "approval already used"), approval:)
    end

    def record(verdict, approval: nil)
      Decision.append(outcome: verdict.outcome.to_s, **stored_call, policy: verdict.policy, rule: verdict.rule,
                      reason: verdict.reason, **(approval ? approval.decided_columns : {}))
      result(verdict, approval:)
    end

    def result(verdict, approval: nil)
      Result.new(outcome: verdict.outcome, tool:, policy: verdict.policy, rule: verdict.rule,
                 reason: verdict.reason, approval:)
    end

    def stored_call
      @stored_call ||= begin
        actor = Reference.to_person(@actor)
        {
          tool:, args_json: CanonicalJSON.dump(AgentGate.config.filter(@args)), call_id: @call_id, llm_model: @model,
          **actor.columns(:actor), actor_label: actor.label, **Reference.to(@session).columns(:session)
        }
      end
    end

    # Identifies the call by its full arguments, which are not stored, and
    # the rule that wants the approval. If either changes, an approval no
    # longer fits. The key keeps short values, such as an email, from being
    # guessed.
    def fingerprint(verdict)
      actor = Reference.to(@actor)
      session = Reference.to(@session)
      call = [tool, @args, actor.type, actor.id, session.type, session.id, @call_id,
              verdict.policy, verdict.rule, verdict.approver_role]
      OpenSSL::HMAC.hexdigest("SHA256", AgentGate.config.fingerprint_key, CanonicalJSON.dump(call))
    end
  end
end

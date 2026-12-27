# frozen_string_literal: true

require "openssl"

module RailsAiGate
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
      return record(verdict) if verdict.denied?
      return start(verdict) if verdict.allowed?

      approval = open_approval(verdict)
      case approval.status
      when "pending" then result(verdict, approval:)
      when "approved" then start(verdict.with(outcome: :allowed), approval)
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
      policy = RailsAiGate.registry[tool]
      return Verdict.new(outcome: :denied, reason: "no policy covers this tool") unless policy

      if @call_id.nil? && policy.side_effects?(tool)
        return Verdict.new(outcome: :denied, policy: policy.name,
                           reason: "this tool has side effects, so the call needs a call_id")
      end

      policy.evaluate(tool:, args: @args, actor: @actor, session: @session)
    end

    private

    def open_approval(verdict)
      details = { policy: verdict.policy, rule: verdict.rule, reason: verdict.reason,
                  approver_role: verdict.approver_role, expires_at: verdict.expires_in&.from_now }
      Approval.open_for(fingerprint(verdict), stored_call.merge(details))
    end

    # Being allowed and being started are two steps. This is the second: it
    # claims the one run the call gets, or carries on the one that paused.
    def start(verdict, approval = nil)
      key = execution_key(approval)
      return record(verdict, approval:) unless key

      Decision.transaction do
        execution = Execution.claim(key, tool:, call_id: @call_id, approval_id: approval&.id&.to_s)
        next record(verdict.with(outcome: :denied, reason: execution.refusal), approval:) if execution.refusal

        approval&.close!
        record(verdict, approval:, execution:)
      end
    end

    # The arguments are left out: one call id is one run, whatever it asks.
    def execution_key(approval)
      if @call_id
        session = Reference.to(@session)
        digest([session.type, session.id, @call_id])
      elsif approval
        "approval-#{approval.id}"
      end
    end

    def record(verdict, approval: nil, execution: nil)
      outcome = execution&.resumed? ? "resumed" : verdict.outcome.to_s
      decision = Decision.append(outcome:, **stored_call, policy: verdict.policy, rule: verdict.rule,
                                 reason: verdict.reason, **(approval ? approval.decided_columns : {}))
      result(verdict, approval:, execution:, decision:)
    end

    def result(verdict, approval: nil, execution: nil, decision: nil)
      Result.new(outcome: verdict.outcome, tool:, policy: verdict.policy, rule: verdict.rule,
                 reason: verdict.reason, approval:, execution:, decision:)
    end

    def stored_call
      @stored_call ||= begin
        actor = Reference.to_person(@actor)
        {
          tool:, args_json: CanonicalJSON.dump(RailsAiGate.config.filter(@args)), call_id: @call_id, llm_model: @model,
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
      digest([tool, @args, actor.type, actor.id, session.type, session.id, @call_id,
              verdict.policy, verdict.rule, verdict.approver_role])
    end

    def digest(values)
      OpenSSL::HMAC.hexdigest("SHA256", RailsAiGate.config.fingerprint_key, CanonicalJSON.dump(values))
    end
  end
end

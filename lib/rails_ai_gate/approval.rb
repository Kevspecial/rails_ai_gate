# frozen_string_literal: true

module RailsAiGate
  # A call that waits for a person, or did.
  #
  #   approval = RailsAiGate::Approval.pending.first
  #   approval.approve!(by: current_user, note: "Verified with customer")
  class Approval < Record
    STATUSES = %w[pending approved rejected expired].freeze

    validates :status, inclusion: { in: STATUSES }

    scope :pending, -> { where(status: "pending").where("expires_at IS NULL OR expires_at > ?", Time.current) }
    # The approvals that agents of these people asked for, as in
    # <tt>Approval.pending.requested_by(current_account.users)</tt>.
    scope :requested_by, lambda { |people|
      where(actor_type: people.klass.polymorphic_name, actor_id: people.ids.map(&:to_s))
    }
    scope :overdue, -> { where(status: "pending").where(expires_at: ..Time.current) }

    class << self
      # Finds the approval for a call or opens one. +active_key+ is unique
      # while an approval is open, so two processes cannot open two.
      def open_for(fingerprint, attributes)
        existing = current(fingerprint, attributes[:call_id])
        return existing.tap(&:expire_if_overdue!) if existing

        Decision.transaction(requires_new: true) do
          approval = create!(**attributes, fingerprint:, active_key: fingerprint, status: "pending")
          Decision.append(outcome: "approval_requested", **approval.audit_columns)
          approval.announce
          approval
        end
      rescue ActiveRecord::RecordNotUnique
        uncached { find_by!(active_key: fingerprint) }
      end

      # Closes every approval whose time is up, and returns how many. Run
      # it on a schedule so that waiting chats hear about it.
      def expire_overdue!
        overdue.find_each.count(&:expire_if_overdue!)
      end

      private

      # With a call id, what was decided for that call stays decided.
      def current(fingerprint, call_id)
        uncached do
          next find_by(active_key: fingerprint) unless call_id

          where(fingerprint:).order(:created_at, :id).last
        end
      end
    end

    STATUSES.each { |name| define_method(:"#{name}?") { status == name } }

    # Lets the call start once. +by+ must pass config.authorize_approver.
    # +expires_at+ is the deadline for this step only. An approved call may
    # start later, and its policy is checked again when it does.
    def approve!(by:, note: nil)
      decide!("approved", "approval_granted", by:, note:)
    end

    # Refuses the call. The model reads +note+.
    def reject!(by:, note: nil)
      decide!("rejected", "approval_rejected", by:, note:)
    end

    def decided_by
      Reference.new(decided_by_type, decided_by_id, decided_by_label).load
    end

    # The run of the approved call, or nil before it starts.
    def execution
      Execution.find_by(approval_id: id.to_s)
    end

    # Asking for the same thing after the call started is a new request.
    def close! # :nodoc:
      self.class.where(id:).update_all(active_key: nil)
    end

    # Returns true when this closed the approval.
    def expire_if_overdue! # :nodoc:
      return false unless pending? && expires_at&.past?

      Decision.transaction do
        next false unless move("pending", "expired", active_key: nil)

        Decision.append(outcome: "approval_expired", **audit_columns)
        resume
        true
      end
    end

    def announce # :nodoc:
      ActiveRecord.after_all_transactions_commit do
        RailsAiGate.config.approval_requested_hooks.each do |hook|
          hook.call(self)
        rescue StandardError => e
          RailsAiGate.config.report(e, approval_id: id)
        end
      end
    end

    # What the audit log keeps about this approval.
    def audit_columns # :nodoc:
      slice(:tool, :args_json, :call_id, :llm_model, :policy, :rule, :reason, :actor_type, :actor_id, :actor_label,
            :session_type, :session_id)
        .symbolize_keys.merge(decided_columns)
    end

    def decided_columns # :nodoc:
      { approval_id: id.to_s, approver_type: decided_by_type, approver_id: decided_by_id,
        approver_label: decided_by_label }
    end

    private

    def decide!(status, outcome, by:, note:)
      raise ArgumentError, "by: must name who decided" if by.nil?

      unless RailsAiGate.config.may_decide?(by, self)
        raise NotAuthorized, "config.authorize_approver does not let #{Reference.to(by).label} decide this approval" \
                             "#{", which asks for #{approver_role}" if approver_role}"
      end

      expire_if_overdue!
      person = Reference.to_person(by)
      changes = { **person.columns(:decided_by), decided_by_label: person.label, decided_at: Time.current, note: }
      changes[:active_key] = nil if status == "rejected"

      Decision.transaction do
        raise AlreadyDecided, "this approval is already #{reload.status}" unless move("pending", status, **changes)

        Decision.append(outcome:, **audit_columns, reason: note.presence || reason)
        resume
      end
      self
    end

    # Changes the status only if it is still +from+, so of two people who
    # decide at once, one wins.
    def move(from, to, **changes)
      changes = { status: to, updated_at: Time.current, **changes }
      return false unless self.class.where(id:, status: from).update_all(changes) == 1

      reload
      true
    end

    def resume
      job = RailsAiGate.config.resume_job or return

      ActiveRecord.after_all_transactions_commit { job.to_s.constantize.perform_later(self) }
    end
  end
end

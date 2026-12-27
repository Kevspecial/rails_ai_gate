# frozen_string_literal: true

module AgentGate
  class Configuration
    # Key for the HMAC that ties an approval to the exact arguments that
    # were approved. Rails apps get one derived from secret_key_base.
    attr_writer :fingerprint_key

    # Decides who may approve. Receives the approver and the Approval, and
    # returns true or false. Without one, an approver must answer
    # agent_gate_role?(role) with true whenever the rule names a role.
    attr_accessor :authorize_approver

    # Text stored to identify an actor or approver in the audit log.
    # Defaults to "User#42", which holds no personal data.
    attr_accessor :actor_label

    # Name of the job that carries on after an approval is decided. It is
    # enqueued with the Approval.
    attr_accessor :resume_job

    # Receives errors raised inside rules and hooks. Defaults to
    # Rails.error.report.
    attr_accessor :on_error

    attr_reader :approval_requested_hooks, :redactions

    def initialize
      @redactions = []
      @approval_requested_hooks = []
      @authorize_approver = lambda do |approver, approval|
        next true if approval.approver_role.nil?

        approver.respond_to?(:agent_gate_role?) && approver.agent_gate_role?(approval.approver_role.to_sym)
      end
      @on_error = lambda do |error, context|
        Rails.error.report(error, handled: true, context:) if defined?(Rails.error)
      end
    end

    # Hides matching arguments before anything is written. Takes what
    # ActiveSupport::ParameterFilter takes, so :email also hides
    # customer_email, at any depth.
    def redact(*filters)
      @redactions.concat(filters.flatten)
      @parameter_filter = nil
    end

    def filter(args)
      @parameter_filter ||= ActiveSupport::ParameterFilter.new(@redactions)
      @parameter_filter.filter(args)
    end

    def fingerprint_key
      @fingerprint_key || raise(ConfigurationError, "Set AgentGate.config.fingerprint_key to a secret string")
    end

    def report(error, **context)
      on_error&.call(error, context)
    end
  end
end

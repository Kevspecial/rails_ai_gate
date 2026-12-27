# frozen_string_literal: true

module RailsAiGate
  class Configuration
    # Key for the HMAC that ties an approval to the exact arguments that
    # were approved. Rails apps get one derived from secret_key_base.
    attr_writer :fingerprint_key

    # Decides who may approve or reject. Receives the person and the
    # Approval, and returns true or false. Nobody may until this is set. In
    # an app with accounts, check the account as well as the role.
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
      @fingerprint_key || raise(ConfigurationError, "Set RailsAiGate.config.fingerprint_key to a secret string")
    end

    def may_decide?(person, approval)
      unless authorize_approver
        raise ConfigurationError, "Set RailsAiGate.config.authorize_approver to say who may approve"
      end

      authorize_approver.call(person, approval) == true
    end

    def report(error, **context)
      on_error&.call(error, context)
    end
  end
end

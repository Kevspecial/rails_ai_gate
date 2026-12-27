# frozen_string_literal: true

module RailsAiGate
  class Error < StandardError; end
  class ConfigurationError < Error; end

  # Raised by check! when a call does not go ahead. Carries the Result.
  class Refused < Error
    attr_reader :result

    delegate :tool, :policy, :rule, :reason, to: :result

    def initialize(result)
      @result = result
      super(result.message)
    end
  end

  class Denied < Refused; end

  class ApprovalRequired < Refused
    delegate :approval, to: :result
  end

  # The approver may not decide this approval.
  class NotAuthorized < Error; end

  # The approval was already decided, or it expired.
  class AlreadyDecided < Error; end

  # The audit log no longer matches what was written.
  class ChainBroken < Error; end
end

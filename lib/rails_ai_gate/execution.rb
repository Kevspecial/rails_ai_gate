# frozen_string_literal: true

module RailsAiGate
  # One run of one tool call. An approval says a call may run. This says
  # that it did, so a call starts at most once whatever its approval says.
  # Only a run that paused, as when a tool asks a question, may go on.
  #
  # A run that never reported back stays "started" and does not start again,
  # because nobody can tell how far it got. "finished" only means that the
  # tool returned. Whether the refund or other external action succeeded is
  # for the tool to know, and it needs an idempotency key of its own.
  class Execution < ActiveRecord::Base
    self.table_name = "rails_ai_gate_executions"

    STATUSES = %w[started paused finished failed].freeze
    REFUSALS = {
      "started" => "this call already started and has not reported back",
      "finished" => "this call already ran",
      "failed" => "this call already ran and failed"
    }.freeze

    validates :status, inclusion: { in: STATUSES }

    # Returns the run that +key+ may start or resume now, or one with a
    # refusal. The unique index on key lets one process start it, and the
    # update lets one resume it.
    def self.claim(key, **)
      transaction(requires_new: true) { create!(key:, status: "started", started_at: Time.current, **) }
    rescue ActiveRecord::RecordNotUnique
      uncached { find_by!(key:) }.tap(&:claim_again)
    end

    STATUSES.each { |name| define_method(:"#{name}?") { status == name } }

    # Why this call may not run now, or nil.
    attr_reader :refusal

    def resumed? = @resumed || false

    def claim_again # :nodoc:
      @resumed = move("paused", "started")
      @refusal = REFUSALS.fetch(status == "paused" ? "started" : status) unless @resumed
    end

    # Changes the status only if it is still +from+.
    def move(from, to, **changes) # :nodoc:
      updated = self.class.where(id:, status: from).update_all(status: to, updated_at: Time.current, **changes)
      self.class.uncached { reload }
      updated == 1
    end
  end
end

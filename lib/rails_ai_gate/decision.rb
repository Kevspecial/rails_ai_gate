# frozen_string_literal: true

require "digest"

module RailsAiGate
  # One line of the audit log. Rows are added and never changed. Each holds
  # the hash of the one before it, so an edit or a deletion shows.
  class Decision < Record
    OUTCOMES = %w[
      allowed resumed denied approval_requested approval_granted approval_rejected approval_expired
      paused finished failed
    ].freeze

    HASHED = %w[
      sequence outcome tool args_json policy rule reason actor_type actor_id actor_label session_type session_id
      approver_type approver_id approver_label approval_id call_id llm_model
    ].freeze
    private_constant :HASHED

    validates :outcome, inclusion: { in: OUTCOMES }

    scope :in_order, -> { order(:sequence) }

    class << self
      # Rails reads a table's columns on first use, one thread at a time. If
      # that happens inside a transaction, a thread that holds SQLite's write
      # lock can wait for one that wants it. So this loads them all first.
      def transaction(...)
        [self, Execution, Approval, ChainHead].each do |model|
          model.load_schema
          model.primary_key # Rails 7.2 looks this up separately
        end
        super
      end

      def append(**attributes)
        transaction do
          decision = new(**attributes, created_at: Time.current.floor(6))
          ChainHead.advance do |sequence, prev_hash|
            decision.assign_attributes(sequence:, prev_hash:)
            decision.entry_hash = decision.computed_hash
            decision.save!
            decision.entry_hash
          end
          decision
        end
      end

      # The newest sequence and hash. Store it somewhere your database
      # users cannot write, and pass it to verify_chain! as +anchor+.
      def head
        head = ChainHead.uncached { ChainHead.find_by(id: ChainHead::ID) }
        { sequence: head&.sequence || 0, entry_hash: head&.entry_hash || ChainHead::GENESIS }
      end

      # Checks every row and returns how many there are. Raises ChainBroken
      # if one was edited, removed or added by hand.
      #
      # Someone who can write to the database and knows the format could
      # rebuild the whole chain. An +anchor+ kept elsewhere shows that too.
      def verify_chain!(anchor: nil)
        last = uncached { maximum(:sequence) } || 0
        head = self.head
        raise ChainBroken, "decision #{last} was added by hand" if last > head[:sequence]

        previous = ChainHead::GENESIS
        count = 0
        anchored = anchor.nil? || anchor[:sequence].zero?

        in_batches_by_sequence(head[:sequence]) do |decision|
          count += 1
          broken!(count, "is missing") unless decision.sequence == count
          broken!(count, "does not follow the row before it") unless decision.prev_hash == previous
          broken!(count, "was changed") unless decision.entry_hash == decision.computed_hash

          previous = decision.entry_hash
          if anchor && anchor[:sequence] == count
            broken!(count, "does not match the anchor") unless anchor[:entry_hash] == previous
            anchored = true
          end
        end

        broken!(count + 1, "is missing") unless count == head[:sequence]
        raise ChainBroken, "the chain head does not match the last decision" unless previous == head[:entry_hash]
        raise ChainBroken, "the log ends before the anchor" unless anchored

        count
      end

      private

      # Rows written while this runs come after +last+ and wait for the
      # next check.
      def in_batches_by_sequence(last, size: 1000, &)
        from = 0
        while from < last
          rows = uncached { where(sequence: (from + 1)..last).in_order.limit(size).to_a }
          break if rows.empty?

          rows.each(&)
          from = rows.last.sequence
        end
      end

      def broken!(sequence, problem)
        raise ChainBroken, "decision #{sequence} #{problem}"
      end
    end

    def computed_hash
      values = HASHED.map { |name| self[name] }
      Digest::SHA256.hexdigest(JSON.generate(["v1", prev_hash, created_at.utc.iso8601(6), *values]))
    end

    # What later rows about the same call repeat.
    def call_columns # :nodoc:
      attributes.slice(*(HASHED - %w[sequence outcome])).symbolize_keys
    end

    def approval
      Approval.find_by(id: approval_id) if approval_id
    end

    def approver
      Reference.new(approver_type, approver_id, approver_label).load
    end

    def readonly?
      persisted?
    end

    def delete
      raise ActiveRecord::ReadOnlyRecord, "#{self.class} is append-only"
    end
  end
end

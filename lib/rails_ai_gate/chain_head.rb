# frozen_string_literal: true

module RailsAiGate
  # One row holding the last sequence and hash of the audit log. Updating it
  # makes writers take turns, and it shows when the newest rows are deleted.
  class ChainHead < ActiveRecord::Base
    self.table_name = "rails_ai_gate_chain_heads"

    ID = 1
    GENESIS = ("0" * 64).freeze

    # Yields the next sequence and the hash before it, and stores the hash
    # the block returns. Runs inside the caller's transaction.
    def self.advance
      if bump.zero?
        # Another process may write the first row between these steps, so a
        # row without a head only counts as broken if the head stays missing.
        insert_all([{ id: ID, sequence: 0, entry_hash: GENESIS }]) unless Decision.exists?
        raise ChainBroken, "the chain head is missing" if bump.zero?
      end

      head = uncached { find(ID) }
      where(id: ID).update_all(entry_hash: yield(head.sequence, head.entry_hash))
    end

    # The write comes before the read, so SQLite and Postgres both lock here.
    def self.bump
      where(id: ID).update_all("sequence = sequence + 1")
    end
    private_class_method :bump
  end
end

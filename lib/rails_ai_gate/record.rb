# frozen_string_literal: true

module RailsAiGate
  class Record < ActiveRecord::Base
    self.abstract_class = true
    self.table_name_prefix = "rails_ai_gate_"

    scope :for, lambda { |session|
      reference = Reference.to(session)
      where(session_type: reference.type, session_id: reference.id)
    }

    # The arguments as they were stored, after redaction.
    def args
      JSON.parse(args_json).with_indifferent_access
    end

    def actor
      Reference.new(actor_type, actor_id, actor_label).load
    end

    def session
      Reference.new(session_type, session_id, nil).load
    end
  end
end

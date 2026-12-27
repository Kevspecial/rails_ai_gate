# frozen_string_literal: true

module RailsAiGate
  # How an actor, session or approver is stored: a type, an id and a label.
  # Takes a record, or a plain name such as "nightly-job".
  Reference = Data.define(:type, :id, :label) do
    def self.to(object)
      case object
      when nil then new(nil, nil, nil)
      when String, Symbol then new("String", object.to_s, object.to_s)
      else
        type = object.class.respond_to?(:polymorphic_name) ? object.class.polymorphic_name : object.class.name
        id = object.id.to_s if object.respond_to?(:id) && object.id
        new(type, id, [type, id].compact.join("#"))
      end
    end

    # The same, with the label from config.actor_label.
    def self.to_person(object)
      reference = to(object)
      custom = RailsAiGate.config.actor_label
      object && custom ? reference.with(label: custom.call(object).to_s) : reference
    end

    # Loads the record again, or returns nil when it is gone.
    def load
      return if type.nil?
      return id if type == "String"

      klass = type.safe_constantize
      klass.find_by(klass.primary_key => id) if klass.respond_to?(:find_by) && id
    end

    def columns(prefix)
      { "#{prefix}_type": type, "#{prefix}_id": id }
    end
  end
end

# frozen_string_literal: true

require "json"

module RailsAiGate
  # Writes equal data as equal text, whatever order its keys came in.
  module CanonicalJSON
    def self.dump(value)
      JSON.generate(sort(value.as_json))
    end

    def self.sort(value)
      case value
      when Hash then value.sort.to_h { |key, item| [key, sort(item)] }
      when Array then value.map { |item| sort(item) }
      else value
      end
    end
    private_class_method :sort
  end
end

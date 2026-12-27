# frozen_string_literal: true

module RailsAiGate
  # Knows which policy covers which tool. Named classes are kept by name,
  # so a policy that Rails reloads replaces its old version.
  class Registry
    def initialize
      @policies = {}
    end

    def register(tool, policy)
      current = self[tool]
      if current && current != policy && current.name != policy.name
        raise ConfigurationError, "#{tool} is already covered by #{current}, so #{policy} cannot cover it too"
      end

      @policies[tool.to_s] = policy.name || policy
    end

    # Returns the policy for +tool+, or nil. A class that no longer claims
    # the tool, as after an edit and a reload, does not count.
    def [](tool)
      entry = @policies[tool.to_s]
      policy = entry.is_a?(String) ? entry.safe_constantize : entry
      policy if policy.respond_to?(:tools) && policy.tools.include?(tool.to_s)
    end
  end
end

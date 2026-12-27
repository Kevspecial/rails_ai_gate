# frozen_string_literal: true

module RailsGate
  class Railtie < Rails::Railtie
    generators do
      require "generators/rails_gate/install/install_generator"
      require "generators/rails_gate/policy/policy_generator"
    end

    rake_tasks { load File.expand_path("tasks.rake", __dir__) }

    initializer "rails_gate.defaults" do |app|
      config.after_initialize do
        RailsGate.config.redact(*app.config.filter_parameters)
        if RailsGate.config.instance_variable_get(:@fingerprint_key).nil?
          RailsGate.config.fingerprint_key = app.key_generator.generate_key("rails_gate fingerprint", 32)
        end
      end
    end

    # A policy says which tools it covers when its file loads, so they all
    # have to load up front, in development too.
    config.to_prepare do
      directory = Rails.root.join("app/agent_policies")
      Rails.autoloaders.main.eager_load_dir(directory.to_s) if directory.directory?
    end
  end
end

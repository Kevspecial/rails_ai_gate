# frozen_string_literal: true

require_relative "lib/rails_ai_gate/version"

Gem::Specification.new do |spec|
  spec.name = "rails_ai_gate"
  spec.version = RailsAiGate::VERSION
  spec.authors = ["Kelvin Nwokike"]
  spec.summary = "Pundit for AI agents: policies, human approval and an audit log for every tool call."
  spec.description = "rails_ai_gate sits between an AI agent and the tools it calls. Each call is allowed, sent to a " \
                     "person for approval or blocked by a rule you can name, and every decision is written to a " \
                     "tamper-evident log in your own database. Works with RubyLLM or plain Ruby."
  spec.homepage = "https://github.com/Kevspecial/rails_ai_gate"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.2"

  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir["lib/**/*", "docs/*.md", "README.md", "CHANGELOG.md", "SECURITY.md", "LICENSE"].select do |path|
    File.file?(path)
  end

  spec.add_dependency "activerecord", ">= 7.2"
  spec.add_dependency "activesupport", ">= 7.2"
end

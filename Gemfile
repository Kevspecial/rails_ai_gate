# frozen_string_literal: true

source "https://rubygems.org"

gemspec

gem "minitest"
gem "pg"
gem "rails", ENV.fetch("RAILS_VERSION", "~> 8.1.0")
gem "rake"
gem "rspec"
gem "rubocop", require: false
gem "ruby_llm", ENV.fetch("RUBY_LLM_VERSION", "~> 2.3")
gem "sqlite3"

# ActiveSupport before 8.1 passes JSON an option that json 3 no longer takes.
gem "json", "< 3" if ENV["RAILS_VERSION"]&.match?(/7\.2|8\.0/)

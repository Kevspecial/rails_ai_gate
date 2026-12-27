# Contributing

Issues and pull requests are welcome. For a larger change, open an issue first so we can agree on the approach.

```bash
bundle install
bundle exec rake          # specs and RuboCop, on SQLite
DATABASE_URL=postgres://localhost/rails_ai_gate_test bundle exec rspec
```

The specs drop every table in the database you point them at, so give them an empty one.

Good places to start are adapters for ActiveAgent, Mistri, Raix or langchainrb. An adapter turns a framework's tool
call into `RailsAiGate.authorize` and acts on the result. See `lib/rails_ai_gate/adapters/ruby_llm.rb`.

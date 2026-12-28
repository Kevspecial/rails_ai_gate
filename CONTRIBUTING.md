# Contributing

Issues and pull requests are welcome. For a larger change, open an issue first so we can agree on the approach.

```bash
bundle install
bundle exec rake          # specs and RuboCop, on SQLite
DATABASE_URL=postgres://localhost/rails_ai_gate_test bundle exec rspec
```

The specs drop every table in the database you point them at, so give them an empty one.

Adapters for ActiveAgent, Mistri, Raix or langchainrb may come later. An adapter turns a framework's tool call into
`RailsAiGate.authorize` and acts on the result. See `lib/rails_ai_gate/adapters/ruby_llm.rb`.

## Release

Set the version in `lib/rails_ai_gate/version.rb`, describe it in `CHANGELOG.md` and merge that to `main`. Then run the
[Release workflow](https://github.com/Kevspecial/rails_ai_gate/actions/workflows/release.yml) on `main`. It publishes
the gem and pushes the tag.

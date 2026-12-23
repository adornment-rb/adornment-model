# Contributing to adornment-model

Thank you for helping. Bug reports, documentation fixes and code are all welcome.

adornment-model is built on [adornment-core](https://github.com/adornment-rb/adornment-core) and
used by [adornment-api](https://github.com/adornment-rb/adornment-api) for requests and
responses. A problem with how an endpoint reads or writes JSON may belong in adornment-api; open
it there if you are unsure.

## Before you start

- **Bugs:** open an issue with the smallest model and input that show the problem, what you
  expected, and what happened (the instance, or the errors with their codes and paths). Include
  your Ruby version, your json gem version (`JSON::VERSION`) and whether YJIT was on.
- **Ideas and bigger changes:** open an issue first and describe the use case. Anything that adds
  a field option, a type or a public method is discussed before it is written.

## Setup

Ruby 3.3 or newer (CRuby), with the json gem 2.13 or newer.

```sh
git clone https://github.com/adornment-rb/adornment-model.git
cd adornment-model
bundle install
bundle exec rspec
```

## Checks a pull request must pass

CI runs the suite on Ruby 3.3, 3.4 and 4.0, with and without YJIT, with both the oldest
supported and the newest json gem, and checks the built gem once installed. Run these before you
push:

```sh
bundle exec rspec
RUBYOPT=--yjit bundle exec rspec
JSON_GEM=latest bundle update json && JSON_GEM=latest bundle exec rspec   # json 3.x
```

`JSON_GEM` changes `Gemfile.lock`; restore it before you commit (`git checkout Gemfile.lock`).

- **A change to generated code** changes the recorded source: run `bundle exec rake golden`
  and include the diff of `spec/golden/generated_sources.txt.gz` (the default engine) or
  `spec/golden/rules_sources.txt.gz` (the rules engine) only when the change is intended.
- **A change to validation** should be covered by the conformance suite
  (`lib/adornment/model/rspec/engine_conformance.rb`), which every engine runs.
- **A new seed for the differential fuzz:** `bundle exec rake fuzz:random` compares each engine
  with the plain reference engine on random schemas. A failure prints its seed;
  reproduce it with `SEED=<n> bundle exec rspec spec/fuzz/differential_spec.rb`.
- **Speed:** a change on the hot path keeps the speed gates passing:
  `cd benchmarks && bundle install && ruby check_ratio.rb`, and `ruby check_rules.rb` for the rules
  engine.

The README's [Testing](README.md#testing) section explains what each part of the suite covers.

## How the code is meant to work

- **Declarations become an IR, and engines read only the IR.** [docs/ir.md](docs/ir.md) is the
  contract; [docs/codegen-proposal.md](docs/codegen-proposal.md) explains the default engine,
  which generates specialized Ruby methods per class. `lib/adornment/model/engines/rules/engine.rb`
  says how the `:rules` engine is laid out.
- **Every engine gives the same result**: the same instance, or the same errors with the same
  codes, paths and messages. The conformance suite and the differential fuzz enforce this.
- **Instances are frozen by default, and the caller's objects are never changed.**
- **Validation runs only compiled code**: nothing is reflected or compiled per call after the
  first.

## Pull requests

- One topic per pull request, with a spec that fails without the change.
- Describe the change in `CHANGELOG.md` under an "Unreleased" heading when users will notice it.
- Keep comments and docs about this project's own behavior.

By contributing you agree that your work is released under the [MIT License](LICENSE).

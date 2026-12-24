# adornment-model

Models with typed fields: `Field Integer, gt: 0` above an `attr_reader`. The first use of a class compiles it to Ruby
methods; `validate` returns a frozen instance or a `Failure`. Depends on adornment-core and json 2.13+.

Read [docs/ir.md](docs/ir.md) before changing types, constraints or an engine. [CONTRIBUTING.md](CONTRIBUTING.md) has the
pull request rules, and [docs/plan.md](docs/plan.md) what is decided, open or was tried and dropped: look there before
proposing a feature or a speedup.

## How it fits together

```text
Field / Validates / Model[...]   declaration/, types/
        -> IR (frozen plain data)  schema/builder.rb, schema/nodes.rb, schema/ir.rb
        -> an engine               engines/codegen (default), engines/rules, engines/plain (the reference)
        -> validate, validate_json, validate_attributes, to_h, to_json
```

- An engine reads the IR and nothing else: no annotations, no configuration.
- Coercion is in `coercion/`, constraint checks in `schema/constraints.rb`, message texts in `errors/messages.rb`.
  All engines share them; no engine formats a constraint itself.
- `compilation.rb` turns the first call into a compile; `casing.rb` is `cased(:camel)`; `json_schema.rb` writes schemas;
  `type_adapter.rb` validates one value outside a class (adornment-api uses it for parameters).

## Commands

```sh
bundle exec rspec spec/casing_spec.rb            # one file while you work
bundle exec rspec                                # everything: over a minute in one process
bundle exec rake golden                          # re-record generated source, only for an intended change
bundle exec rake fuzz:random                     # engines against each other on a new seed
SEED=<n> bundle exec rspec spec/fuzz/differential_spec.rb
cd benchmarks && bundle install && ruby check_ratio.rb && ruby check_rules.rb   # speed gates
```

There is no RuboCop here: follow the style of the file.

## Adding or changing behaviour

- **All engines give the same result**: the same instance, or the same errors with the same codes, paths and messages.
  Cover a change in the conformance suite (`lib/adornment/model/rspec/conformance/`), which every engine runs. It ships
  in the gem.
- **A new kind, constraint or field setting** touches the IR, all three engines, JSON Schema, the random schema
  generator (`lib/adornment/model/rspec/random_schemas.rb`), `docs/ir.md` and the README. A new shape of the IR raises
  `IR::VERSION`; a new need of an engine is a feature in `SUPPORTS`.
- **Generated source is recorded** in `spec/golden/*.txt.gz`. When `golden_spec` fails and you did not mean to change
  generated code, the change is wrong: do not re-record. Entries are keyed by an example's position, so add new examples
  at the end of a spec file.
- **`spec/api_snapshot_spec.rb` pins the public API**, error types included. A failure there is a breaking change to
  discuss, not a snapshot to update.

## Traps

- Never freeze or change the caller's input.
- Regexps need care: a `pattern:` that can backtrack takes the class's `pattern_timeout:`, and JSON Schema gets one only
  when ECMA-262 can say the same.
- Input is hostile: depth is limited (`max_depth:`), also in a Fiber's small stack, and time must follow the size of the
  input. `conformance/hostile_input.rb` has the cases.
- `JSON_GEM=oldest|latest` picks the json gem, as CI does, and changes `Gemfile.lock`: restore it afterwards.
- A speed ratio from one or two rounds is noise. Do not edit `lib/` while a suite or benchmark runs: both start new
  processes that would read half a change.
- The tracked `Gemfile.lock` may name an older adornment-core than the newest release.

# Benchmarks

Version 0.2.3 (the tables are of 0.2.0 unless their section says otherwise; what 0.2.3 changed is in
"Speed that depends on earlier input"): flat scalars, optional fields and defaults, nested DTOs, lists, invalid input, `validate_json`,
`validate_attributes`, `to_h` and `to_wire`, the codegen and rules engines, and 0.2.0 against 0.1.0.

## How to run

```sh
cd benchmarks
bundle install        # its own Gemfile: benchmark-ips, dry-schema, dry-struct, this gem
ruby run.rb           # every implementation, interpreter and YJIT, 3 rounds
REUSE=1 ruby run.rb   # this gem only; dry and plain Ruby from the last results
ruby check_ratio.rb   # the speed gate (below); run after every phase
ruby compare.rb 0.1.0 # this version against a published one (below)
ruby attributes.rb    # validate_attributes vs a Hash copied by hand (below)
ruby json.rb          # validate_json vs JSON.parse + validate (below)
ruby codegen.rb       # adornment-model only: runtime per entry point, compile and require time (below)
```

`run.rb` runs one process per implementation, JIT and round, rounds outermost so slow drift of
the machine spreads over every implementation. It writes the raw rounds to
`benchmarks/results/<ruby>-<platform>.json` and the table to `.md`. Env: `ROUNDS=` (3), `TIME=` and
`WARMUP=` (2 and 1 seconds per benchmark-ips window).

`REUSE=1` takes dry-schema and plain Ruby from `results/<ruby>-<platform>.json`, so that only this gem's
engines run. They are measured again when the Ruby, the processor, the profiles, `suite.rb` or the versions of dry
have changed since. Their speed then comes from another day, so before a release, or for a difference of a few
percent, run it without the flag.

- **Cells:** the mean of the rounds ± error.
- **Error:** the sample standard deviation across rounds as a percentage of the mean, or the
  largest benchmark-ips error of one round when that is larger.
- **Allocations:** `GC.stat(:total_allocated_objects)` deltas over 10,000 calls after 2,000
  warmup calls, with GC disabled.

## Speed gate

`check_ratio.rb` runs adornment-model (codegen), the robust plain-Ruby baseline and the naive one
on the valid-input cases only, 3 rounds, with and without YJIT. It exits 1 if codegen falls below
`MIN_RATIO` (0.7) of the **robust** baseline's mean iterations per second on any case. Codegen
against the naive baseline is printed for information.

The robust baseline (`profiles/robust.rb`, 2026-10-22) is each profile's hand-written validator
rewritten to keep adornment-model's invariant ("Robustness" in docs/codegen-proposal.md): the entry guard, the
text check, finite Floats, `Module#===` type checks and nil tests that call no method of the value.
Before it, the gate compared adornment-model, which does all of these, with a baseline that does none.

| run | cases | lowest (interpreter) | lowest (YJIT) | range |
|---|---|---|---|---|
| phase 2, as first built | 12 | 0.96 (defaults used) | 0.85 (defaults used) | 0.85–1.15 |
| phase 2 + codegen audit | 12 | 0.98 (defaults used) | 0.99 (flat text) | 0.98–1.13 |
| phase 3 (nested DTOs, Array errors) | 16 | 0.90 (nested, frozen strings) | 0.95 (flat text) | 0.90–1.16 |
| phase 4 (lists; key guard, max_depth, IR) | 20 | 0.89 (nested) | 0.95 (nested) | 0.89–1.21 |
| robustness fixes (`===`, R1–R3, nil tests; 3a23a98), vs naive | 20 | **0.62 (nested, frozen strings): FAIL** | 0.78 (nested, frozen strings) | 0.62–1.11 |
| same code, vs robust | 20 | 1.04 (nested, frozen strings) | 0.94 (flat text) | 0.94–1.26 |
| phase 5 (inheritance) + `validate_json`, vs robust | 20 | 1.04 (flat text; nested) | 0.94 (flat text) | 0.94–1.22 |
| 0.1.0 (full `run.rb` run; + `to_h`, custom validators) | 20 | 1.05 (nested) | 0.93 (flat text) | 0.93–1.29 |
| 0.2.0 (full `run.rb` run, 2026-12-23) | 20 | 1.02 (nested) | 0.92 (flat text) | 0.92–1.29 |

Rows up to the robustness fixes compare with the naive baseline (then the only one), later rows
with the robust one. A first phase 5 run failed on one case (YJIT flat strict, 0.44). The cause
was the benchmark, not the gem: a refactor of `profiles/flat.rb` made the lax and strict lambdas
share one block, so one call site saw two receiver classes. With one lambda per mode again,
that case measured 5.12M (1.09), as before. Every run but the last: 2026-10-22, same machine. On the robustness row, the naive
ratios of the same run were 0.63–0.88 (interpreter) and 0.79–1.13 (YJIT).

## 0.2.0 against 0.1.0 (2026-12-23)

`ruby compare.rb 0.1.0`: this version and the published gem on the same five profiles (`compare.rb` has three more
since 0.2.3: maps, lists of lists, `Any`), interleaved, 3 rounds, every
profile in a process of its own. Ruby 4.0.5, Apple M5, codegen. All rows:
`results/compare-0.1.0-4.0.5-arm64-darwin25.md`. Calls per second; the ratio is 0.2.0's speed to 0.1.0's.

| case | interp. 0.1.0 | interp. 0.2.0 | ratio | YJIT 0.1.0 | YJIT 0.2.0 | ratio |
|---|---|---|---|---|---|---|
| flat, `validate`, valid | 2.27M | 2.23M | 0.98x | 6.51M | 6.71M | 1.03x |
| flat, `validate`, invalid | 813k | 806k | 0.99x | 1.67M | 1.67M | 1.00x |
| flat, `to_h` | 8.86M | 8.00M | 0.90x | 13.92M | 13.79M | 0.99x |
| flat, `to_wire` | 1.08M | 7.51M | 6.97x | 1.51M | 12.31M | 8.15x |
| nested, `validate`, valid | 1.23M | 1.23M | 1.00x | 4.40M | 4.39M | 1.00x |
| nested, `validate`, invalid | 863k | 866k | 1.00x | 2.94M | 2.87M | 0.98x |
| nested, `to_h` | 4.61M | 4.15M | 0.90x | 8.57M | 8.72M | 1.02x |
| nested, `to_wire` | 508k | 3.86M | 7.60x | 885k | 7.86M | 8.89x |
| patterns, `validate`, valid | 2.18M | 2.18M | 1.00x | 4.55M | 4.66M | 1.02x |
| patterns, `validate`, invalid | 2.39M | 2.39M | 1.00x | 6.39M | 6.32M | 0.99x |
| patterns, `to_h` | 13.16M | 11.89M | 0.90x | 20.29M | 20.32M | 1.00x |
| patterns, `to_wire` | 2.16M | 11.37M | 5.27x | 3.17M | 19.21M | 6.06x |
| recursive, `validate`, valid | 26k | 26k | 1.00x | 78k | 78k | 1.01x |
| recursive, `validate`, invalid | 19k | 19k | 1.01x | 47k | 47k | 1.00x |
| recursive, `to_h` | 71k | 70k | 0.99x | 153k | 147k | 0.96x |
| recursive, `to_wire` | 15k | 67k | 4.46x | 24k | 139k | 5.79x |
| array 1000, `validate`, valid | 2.5k | 2.5k | 0.99x | 6.9k | 6.9k | 0.99x |
| array 1000, `validate`, invalid | 2.1k | 2.1k | 1.00x | 7.0k | 6.5k | 0.94x |
| array 1000, `to_h` | 11k | 10k | 0.98x | 21k | 20k | 0.97x |
| array 1000, `to_wire` | 1.6k | 10k | 6.33x | 2.3k | 18k | 7.56x |

All rows in short, and the times to compile and load:

| what | interpreter | YJIT |
|---|---|---|
| `validate`, `validate_json`, `new`, `validate_to_h`, valid and invalid (35 rows) | 0.97–1.03x | 0.94–1.11x |
| `to_h` | 0.90–0.99x | 0.96–1.02x |
| `to_wire` | 4.5–7.6x | 5.8–8.9x |
| compiling 50 classes | 57.0 → 36.4 ms | 55.3 → 32.9 ms |
| compiling 500 classes | 612 → 390 ms | 552 → 349 ms |
| compiling the first class of a process | 1.2 → 0.8 ms | 3.0 → 6.2 ms |
| `require "adornment/model"` | 11.1 → 14.5 ms | 11.2 → 14.5 ms |

- **`to_wire`** is generated for each class now, and allocates only the Hashes and Arrays it returns.
- **`to_h`** checks that the object is of the class itself, not of a subclass that may leave a field
  `Unset`: about 10 ns per object in the interpreter, nothing measurable with YJIT.
- **`require`** loads 76 files instead of 39. About half of the 3 ms is the rules engine. Each class
  then compiles about 0.4 ms faster, so from about 8 classes on an application starts faster.
- **The first class with YJIT** takes longer because YJIT compiles the generator itself then.

## validate_json (0.2.3, 2026-12-25)

`ruby json.rb` compares, on each profile's JSON source, `validate(JSON.parse(source))`,
`validate(JSON.parse(source, freeze: true))`, and `validate_json(source)`. The last runs the
trusted variant, with no entry guard and no subclass copies. 3 rounds of 1 second, Ruby 4.0.5, a process for each
case, results in `results/json-4.0.5-arm64-darwin25.md`.

| | interpreter | YJIT |
|---|---|---|
| validate_json vs parse+validate, flat and defaults | 0.94–1.00x | 1.00–1.01x |
| nested / array cases | 1.09–1.19x | 1.04–1.09x |

(Flat strict in the interpreter shows 1.13x in the results file, with ±34% on one side: not a result.)

JSON.parse is most of the cost: under YJIT, `validate` of a parsed flat document runs at
5.1M/s, and parse plus validate at 2.0M/s. So skipping the per-object guards shows only where
there are many objects (nested, 1000 items) and in the interpreter. Most other differences are
within the ± figures.

Measured on the way:
- **The wrapper:** a first `validate_json` was 0.83–1.20x of parse+validate. Its parse step
  called `JSON.parse(source, **options)`, and json 3.1's `parse` takes keyword arguments: even
  an empty `**{}` cost ~40 ns per call (3.32M → 2.92M/s). With no options for string keys and
  one literal keyword for symbol keys, the wrapper costs 2–8%.
- **`freeze: true`:** frozen parsing saves the string copies (3 allocations instead of 7 on
  flat). It was no faster in two runs (`parse(freeze)+validate` against `parse+validate`, within
  the ± figures) and costs a keyword, so `validate_json` parses without it.
- An earlier comparison that seemed to favor no freezing was confounded. Its fastest column
  skipped the wrapper, whichever freeze setting it used.

## validate_attributes (2026-12-23)

`ruby attributes.rb`: an order with 20 lines, to the Hash a response is made of. An application that has objects,
or Hashes with Symbol keys, can copy them by hand into a Hash with String keys and call `validate_to_h`, or call
`validate_attributes_to_h`. A String Hash needs no copy: its first column is `validate_to_h` alone. 3 rounds, Ruby
4.0.5; mean microseconds per call ± error / objects allocated per call.

### interpreter

| source, engine | copy + validate_to_h | validate_attributes_to_h | validate_attributes |
|---|---|---|---|
| object, codegen | 8.2 ±1% / 44 | 10.1 ±7% / 22 | 10.9 ±1% / 42 |
| object, rules | 8.7 ±8% / 44 | 10.6 ±2% / 22 | 11.5 ±1% / 42 |
| Symbol Hash, codegen | 8.4 ±1% / 44 | 7.8 ±1% / 22 | 8.8 ±1% / 42 |
| Symbol Hash, rules | 8.8 ±3% / 44 | 8.7 ±10% / 22 | 9.5 ±1% / 42 |
| String Hash, codegen | 6.7 ±12% / 22 | 9.2 ±21% / 22 | 9.8 ±2% / 43 |
| String Hash, rules | 6.9 ±0% / 22 | 9.4 ±0% / 22 | 10.7 ±1% / 43 |

### YJIT

| source, engine | copy + validate_to_h | validate_attributes_to_h | validate_attributes |
|---|---|---|---|
| object, codegen | 3.4 ±3% / 44 | 2.2 ±10% / 22 | 2.2 ±1% / 42 |
| object, rules | 3.4 ±1% / 44 | 2.2 ±1% / 22 | 2.3 ±2% / 42 |
| Symbol Hash, codegen | 3.7 ±2% / 44 | 2.4 ±2% / 22 | 2.5 ±2% / 42 |
| Symbol Hash, rules | 3.7 ±3% / 44 | 2.6 ±7% / 22 | 2.6 ±10% / 42 |
| String Hash, codegen | 2.3 ±15% / 22 | 3.2 ±4% / 22 | 3.3 ±1% / 43 |
| String Hash, rules | 2.2 ±3% / 22 | 3.3 ±2% / 22 | 3.4 ±3% / 43 |

- **With YJIT** `validate_attributes_to_h` takes about two thirds of the time of the copy and `validate_to_h`, and
  half the objects.
- **Without YJIT** it is no faster than a copy written by hand: 23% slower for objects, 7% faster for Symbol Hashes.
- **A Hash with String keys** is read faster by `validate_to_h` (2.3 against 3.2 µs with YJIT), which looks only
  for those keys.

## Speed that depends on earlier input (0.2.3, 2026-12-25)

Every table here measures a class that sees one kind of input, in a process of its own. An application validates one
class for a while, then another, or gives a class its first nested object late. With YJIT on Ruby 3.4 and 4.0 that
made up to three times the difference, for as long as the process ran; `spec/late_use_spec.rb` now compares the same
call on classes with different histories, 29 cases on each engine, and fails when one takes 1.5 times the fastest.

| slow cases of 29 | codegen, 0.2.2 | codegen, 0.2.3 | rules, 0.2.2 | rules, 0.2.3 |
|---|---|---|---|---|
| Ruby 4.0.5, macOS | 17 | 0 | 6 | 0 |
| Ruby 3.4.13, Linux | 17 | 0 or 1 | 6 | 0 |
| Ruby 3.3.14, Linux | 0 | 0 | 0 | 0 |

(0 or 1: in nine runs, one case with a map was twice at about 1.5 times the fastest, a different one or none in the
others.)

`validate` of a small class that was first used by a compiled caller: 304 ns before, 105 ns now, as when it is used
first by the interpreter. The "defaults" profile on the rules engine, with its defaults used after inputs that gave
every field: 190 ns before, 98 ns now (106 ns without those inputs). What each table here measures did not change by more than its error (within 2%).

The speed gates on this code (3 rounds of 1 second): codegen is at 0.97 to 1.70 of the robust baseline's speed, and
the rules engine at 0.64 to 1.04 of codegen's. The lowest, "flat strict invalid" in the interpreter, is at its limit of
0.65: nine rounds of that case alone gave 0.65 to 0.71, and 0.68 to 0.72 for 0.2.2. The rules engine takes the same time
there as in 0.2.2; codegen is 3% faster.

## The rules engine against codegen (0.2.1, 2026-12-23)

`ruby check_rules.rb`: every case in a process of its own, 3 rounds, Ruby 4.0.5. The speed of `engine: :rules`
as a share of codegen's. The script exits 1 when a case falls below its limit: 0.85 for input that is valid as
given, 0.7 (YJIT) and 0.65 (interpreter) for input that is converted or refused.

| case | interpreter | YJIT |
|---|---|---|
| flat lax valid (typed) | 0.98 | 0.99 |
| flat lax valid (typed, frozen strings) | 1.02 | 1.00 |
| flat lax valid (text) | 0.80 | 0.93 |
| flat lax invalid | 0.74 | 0.84 |
| flat strict valid | 0.98 | 0.97 |
| flat strict invalid | 0.69 | 0.82 |
| defaults lax valid (all given) | 1.05 | 1.01 |
| defaults lax valid (defaults used) | 0.93 | 0.96 |
| defaults lax invalid | 0.72 | 0.85 |
| nested lax valid | 0.94 | 1.01 |
| nested lax valid (frozen strings) | 0.96 | 0.99 |
| nested lax invalid (4 errors, 2 levels down) | 0.73 | 0.74 |
| array 1000 lax valid | 1.00 | 1.02 |
| array 1000 lax valid (frozen strings) | 0.99 | 1.00 |
| array 1000 lax every item invalid | 0.93 | 0.90 |

In 0.2.3 (2026-12-25, 3 rounds of 0.8 seconds) these cases are within 0.07 of the table, and the gate has six more,
valid input as given of one list or map (`profiles/lists.rb`). Before that day it measured no list of anything but a class.

| case | interpreter | YJIT |
|---|---|---|
| list of 100 Integers | 1.88 | 1.49 |
| list of 100 Integers, half of them nil | 1.08 | 1.25 |
| list of 100 Strings, half of them nil | 0.74 | 0.80 |
| list of 100 objects or nil | 0.72 | 0.86 |
| 10 lists of 10 Integers | 0.57 | 0.75 |
| map of 10 lists of 10 Integers | 0.65 | 0.77 |

The two lists with nil items were at 0.45 and 0.50 (0.48 and 0.73 with YJIT) when each item was a call of its rule, as
in 0.2.2. The last four have a limit of their own: 0.5, and 0.65 with YJIT.

In 0.2.0 (two rounds, the same machine): strict invalid 0.45 (0.57 with YJIT), lax invalid 0.63 (0.85), text
0.68 (0.94), defaults invalid 0.61, errors two levels down 0.64 (0.69). The lowest line with YJIT, errors two
levels down, was measured four more times on its own: 0.73 each time.

## Profiles

### "flat"

Five fields, string keys, undeclared keys forbidden:

| field | type | constraints |
|---|---|---|
| id | Integer | > 0 |
| name | String | 1..50 characters |
| email | String | matches `/@/` |
| age | Integer | 0..150 |
| active | Boolean | |

Inputs come from `JSON.parse`, so their strings are mutable. "frozen strings" uses
`JSON.parse(..., freeze: true)`. "text" is form-style input (`"42"`, `"true"`); "invalid" fails
every field.

### "defaults" (phase 2)

Lax, string keys, undeclared keys forbidden.

| field | type | missing key gives |
|---|---|---|
| id | Integer > 0 | an error (required) |
| role | String, at most 10 characters | `"user"` |
| nick | String or nil (optional) | `nil` |
| limit | Integer <= 100 or nil (optional) | `10` |
| active | Boolean | `true` |

"all given" sends every key; "defaults used" sends only `id`; "invalid" fails four fields.

### "nested" (phase 3)

Three levels, lax, string keys, undeclared keys forbidden at every level:

| class | fields |
|---|---|
| Customer | name: String 1..50 characters; address: Address |
| Address | street: String, at least 1 character; city: String; geo: Geo |
| Geo | lat: Float -90..90; lng: Float -180..180 |

"invalid" fails four fields at two depths (`address.street`, `address.city`, `address.geo.lat`,
`address.geo.lng`). dry nests `hash do ... end` schemas and nested dry-struct classes; the
plain baseline is one hand-written validator per class, prefixing nested errors into a path
Hash.

### "array" (phase 4)

An order with 1000 nested items, lax, string keys, undeclared keys forbidden:

| class | fields |
|---|---|
| Order | items: [Item], at most 5000 items |
| Item | sku: String matching `/\A[A-Z0-9-]+\z/`; qty: Integer > 0; price: Float >= 0 |

"every item invalid" fails `sku` and `qty` in each of the 1000 items (2000 errors). dry uses
`value(:array, max_size?: 5000).each { hash { ... } }` and `Types::Array.of(ItemStruct)`; the plain
baseline loops with `each_with_index` and
prefixes item errors into a path Hash.

### Implementations

| implementation | lax | strict | what it returns |
|---|---|---|---|
| adornment-model | `mode: :lax` | `mode: :strict` | frozen instance or `Failure` (paths → issues) |
| dry-schema + dry-struct | `Dry::Schema.Params` | `Dry::Schema.JSON` | `Dry::Struct` instance or the schema result |
| plain Ruby | hand-written | hand-written | frozen instance or a `{field => Symbol}` Hash |
| plain Ruby, robust (the speed gate only) | hand-written, adornment-model's invariant | hand-written, adornment-model's invariant | the same |

dry uses `optional(...)` keys with `maybe`, and dry-struct defaults.

The implementations do not do exactly the same work:

- **plain Ruby** is the "ideal" lower bound. Its errors are Symbols keyed by Symbol: no paths,
  no messages. The flat baseline reads `input["k"]` and does not tell a missing key from `nil`.
  The defaults baseline does, counting keys as it reads them, as adornment-model does. A first version
  called `input.keys` and allocated an Array per call; it was fixed before this run.
- **dry-schema** coerces with dry-types' own rules. Its JSON processor is close to, but not the
  same as, adornment-model's `mode: :strict`. `config.validate_keys = true` forbids undeclared keys.

## Results

Ruby 4.0.5 (arm64-darwin25, Apple M5), 2026-12-23, 3 rounds, adornment-model 0.2.0 with codegen and with the
rules engine (none of the profiles declares a validator). The plain engine is a reference, not built for speed. Mean iterations per second ± error / objects allocated per call. Treat
differences under ~10%, and any cell with a large ± figure, as noise. "plain Ruby" is the naive hand-written
validator; the robust one, which keeps adornment-model's invariant, is only in the [speed gate](#speed-gate).

### Interpreter

| case | adornment-model (codegen) | adornment-model (rules engine) | dry-schema + dry-struct | plain Ruby | codegen vs dry | codegen vs plain Ruby | rules vs dry | rules vs plain Ruby | rules vs codegen |
|---|---|---|---|---|---|---|---|---|---|
| flat lax valid (typed) | 1.94M ±2% / 3.0 | 1.92M ±1% / 3.0 | 73k ±1% / 51.0 | 2.43M ±1% / 3.0 | 26.7x | 0.80x | 26.5x | 0.79x | 0.99x |
| flat lax valid (typed, frozen strings) | 2.18M ±3% / 1.0 | 2.17M ±2% / 1.0 | 72k ±5% / 51.0 | 2.86M ±0% / 1.0 | 30.4x | 0.76x | 30.3x | 0.76x | 1.00x |
| flat lax valid (text) | 1.02M ±1% / 3.0 | 718k ±1% / 3.0 | 72k ±4% / 51.0 | 1.42M ±1% / 4.0 | 14.2x | 0.72x | 10.0x | 0.51x | 0.70x |
| flat lax invalid | 796k ±1% / 2.0 | 592k ±1% / 2.0 | 48k ±3% / 183.0 | 1.30M ±1% / 3.0 | 16.5x | 0.61x | 12.3x | 0.46x | 0.74x |
| flat strict valid | 1.97M ±1% / 3.0 | 1.94M ±1% / 3.0 | 76k ±1% / 51.0 | 2.43M ±4% / 3.0 | 25.8x | 0.81x | 25.4x | 0.80x | 0.98x |
| flat strict invalid | 1.80M ±1% / 2.0 | 832k ±3% / 3.0 | 57k ±1% / 160.0 | 2.19M ±2% / 2.0 | 31.7x | 0.82x | 14.6x | 0.38x | 0.46x |
| defaults lax valid (all given) | 2.14M ±1% / 3.0 | 2.20M ±1% / 3.0 | 57k ±10% / 83.0 | 2.43M ±1% / 3.0 | 37.7x | 0.88x | 38.8x | 0.91x | 1.03x |
| defaults lax valid (defaults used) | 3.02M ±4% / 1.0 | 2.84M ±3% / 1.0 | 102k ±1% / 47.0 | 3.64M ±3% / 1.0 | 29.8x | 0.83x | 28.0x | 0.78x | 0.94x |
| defaults lax invalid | 867k ±1% / 2.0 | 615k ±4% / 2.0 | 51k ±1% / 168.0 | 1.32M ±1% / 3.0 | 17.0x | 0.66x | 12.1x | 0.46x | 0.71x |
| nested lax valid | 1.05M ±9% / 6.0 | 1.03M ±2% / 6.0 | 52k ±1% / 91.0 | 1.63M ±8% / 6.0 | 20.2x | 0.64x | 19.9x | 0.63x | 0.98x |
| nested lax valid (frozen strings) | 1.20M ±1% / 3.0 | 1.11M ±3% / 3.0 | 52k ±2% / 91.0 | 1.91M ±1% / 3.0 | 23.2x | 0.63x | 21.5x | 0.58x | 0.93x |
| nested lax invalid (4 errors, 2 levels down) | 746k ±1% / 8.0 | 431k ±20% / 11.0 | 38k ±4% / 226.0 | 541k ±1% / 13.0 | 19.6x | 1.38x | 11.3x | 0.80x | 0.58x |
| array 1000 lax valid | 2.5k ±6% / 2002.0 | 2.4k ±5% / 2002.0 | 118 ±8% / 59011.0 | 3.0k ±6% / 2003.0 | 21.0x | 0.82x | 20.8x | 0.81x | 0.99x |
| array 1000 lax valid (frozen strings) | 2.7k ±3% / 1002.0 | 2.6k ±3% / 1002.0 | 117 ±9% / 59011.0 | 3.2k ±8% / 1003.0 | 22.9x | 0.83x | 22.5x | 0.82x | 0.98x |
| array 1000 lax every item invalid | 2.1k ±13% / 3003.0 | 1.7k ±11% / 3004.0 | 92 ±13% / 117024.0 | 1.3k ±10% / 5003.0 | 22.4x | 1.59x | 18.9x | 1.34x | 0.84x |

### YJIT

| case | adornment-model (codegen) | adornment-model (rules engine) | dry-schema + dry-struct | plain Ruby | codegen vs dry | codegen vs plain Ruby | rules vs dry | rules vs plain Ruby | rules vs codegen |
|---|---|---|---|---|---|---|---|---|---|
| flat lax valid (typed) | 5.11M ±4% / 3.0 | 5.00M ±4% / 3.0 | 163k ±1% / 51.0 | 5.24M ±4% / 3.0 | 31.3x | 0.97x | 30.6x | 0.95x | 0.98x |
| flat lax valid (typed, frozen strings) | 6.34M ±4% / 1.0 | 6.16M ±6% / 1.0 | 164k ±1% / 51.0 | 6.49M ±5% / 1.0 | 38.7x | 0.98x | 37.6x | 0.95x | 0.97x |
| flat lax valid (text) | 1.38M ±1% / 3.0 | 1.11M ±1% / 3.0 | 163k ±1% / 51.0 | 1.74M ±1% / 4.0 | 8.5x | 0.79x | 6.8x | 0.64x | 0.80x |
| flat lax invalid | 1.63M ±2% / 2.0 | 1.00M ±9% / 2.0 | 84k ±3% / 183.0 | 1.94M ±1% / 3.0 | 19.3x | 0.84x | 11.9x | 0.52x | 0.62x |
| flat strict valid | 5.17M ±4% / 3.0 | 5.13M ±4% / 3.0 | 164k ±1% / 51.0 | 5.27M ±4% / 3.0 | 31.5x | 0.98x | 31.2x | 0.97x | 0.99x |
| flat strict invalid | 4.11M ±3% / 2.0 | 2.14M ±2% / 3.0 | 96k ±1% / 160.0 | 4.34M ±5% / 2.0 | 42.9x | 0.95x | 22.3x | 0.49x | 0.52x |
| defaults lax valid (all given) | 6.19M ±4% / 3.0 | 6.30M ±3% / 3.0 | 102k ±1% / 83.0 | 6.37M ±4% / 3.0 | 60.7x | 0.97x | 61.8x | 0.99x | 1.02x |
| defaults lax valid (defaults used) | 7.94M ±5% / 1.0 | 4.70M ±3% / 1.0 | 194k ±1% / 47.0 | 8.85M ±6% / 1.0 | 40.8x | 0.90x | 24.1x | 0.53x | 0.59x |
| defaults lax invalid | 1.71M ±1% / 2.0 | 1.09M ±4% / 2.0 | 82k ±1% / 168.0 | 2.06M ±3% / 3.0 | 20.8x | 0.83x | 13.3x | 0.53x | 0.64x |
| nested lax valid | 3.50M ±3% / 6.0 | 3.56M ±2% / 6.0 | 93k ±1% / 91.0 | 4.11M ±3% / 6.0 | 37.5x | 0.85x | 38.1x | 0.87x | 1.02x |
| nested lax valid (frozen strings) | 4.39M ±3% / 3.0 | 4.40M ±4% / 3.0 | 94k ±1% / 91.0 | 5.35M ±5% / 3.0 | 46.7x | 0.82x | 46.8x | 0.82x | 1.00x |
| nested lax invalid (4 errors, 2 levels down) | 2.37M ±3% / 8.0 | 1.01M ±1% / 11.0 | 57k ±1% / 226.0 | 641k ±2% / 13.0 | 41.9x | 3.70x | 17.8x | 1.57x | 0.43x |
| array 1000 lax valid | 7.1k ±8% / 2002.0 | 7.0k ±9% / 2002.0 | 176 ±12% / 59041.0 | 6.7k ±11% / 2003.0 | 40.3x | 1.05x | 39.9x | 1.04x | 0.99x |
| array 1000 lax valid (frozen strings) | 8.2k ±7% / 1002.0 | 8.0k ±6% / 1002.0 | 174 ±14% / 59041.0 | 7.7k ±7% / 1003.0 | 47.1x | 1.06x | 46.3x | 1.04x | 0.98x |
| array 1000 lax every item invalid | 6.5k ±7% / 3003.0 | 5.9k ±4% / 3004.0 | 129 ±14% / 117054.0 | 1.7k ±13% / 5003.0 | 50.7x | 3.91x | 45.9x | 3.54x | 0.91x |

### Reading the numbers

- **Valid input:**
  - Codegen is 8–61x dry-schema + dry-struct.
  - Against plain Ruby, which does none of its robustness checks, it is 0.6–0.9x (interpreter)
    and 0.8–1.1x (YJIT).
- **The rules engine** (experimental; these tables are of 0.2.0, see "The rules engine against codegen"
  for 0.2.1):
  - **Valid input** takes about as long as with codegen (0.93–1.03x its speed). Text that has to be converted
    is slower (0.70x, 0.80x with YJIT). Defaults with YJIT are at 0.59x in this table because the class was first used
    with every field given; since 0.2.3 that makes no difference ("Speed that depends on earlier input").
  - **Invalid input** runs at 0.46–0.84x of codegen's speed in the interpreter and 0.43–0.91x with YJIT.
  - It is 7–62x dry-schema + dry-struct on valid input, 11–46x on invalid input.
- **Missing keys filled by defaults** are the fastest case. Literal defaults are shared frozen
  objects, so a valid input with only `id` allocates just the instance.
- **Allocations on valid input:** one object per instance plus one copy per mutable string.
  With frozen strings, or with defaults, only the instances (3 for three nested levels).
  - A 1000-item array allocates the 1000 items, the list and the order: 1002 with frozen
    strings, 2002 when each `sku` is copied.
  - dry allocates 47–91 objects per flat or nested input (59,011–59,041 for the array).
- **Invalid input** (an Array of path-carrying errors, lazy nested nodes):
  - **flat:** codegen is 0.6–0.9x plain Ruby, 17–43x dry; 0.1.0 is as
    fast (above). The invalid inputs hold `"maybe"` for a Boolean, which is compared with every accepted word;
  - **nested:** 1.4x (interpreter) and 3.7x (YJIT) the naive hand-written validator, which
    prefixes every inner error into a path Hash;
  - **1000 items, every item invalid** (2000 errors): 1.6x and 3.9x plain Ruby, 22–51x dry.
    Codegen allocates one errors Array, one Failure and one node per
    failing item (3003 objects); plain Ruby 5003, dry ~117,000.
  - Strings are copied only once the whole input is valid.
- **Lax text:** coercion runs outside the generated method (`Coerce::Lax*.coerce`, called only
  when the exact check fails). Text input is ~1.9x (interpreter) to ~3.7x (YJIT) slower
  than typed input; dry coerces every value either way.

## Profile of the valid flat path (2026-10-22)

`ruby [--yjit] benchmarks/profile.rb`: the "flat lax valid" case (5 fields, JSON-parsed input),
Ruby 4.0.5, Apple M5.

**Ablation** (benchmark-ips, ns per call). Each variant is built from the class's own generated
source: reads only (the five `input["k"]` lines); reads and checks with no instance; that plus
the instance; the whole method. Each row is the difference between two neighbouring variants;
the benchmark-ips block overhead lands in "hash reads".

| part | YJIT, mutable strings | YJIT, frozen strings | interpreter, mutable | interpreter, frozen |
|---|---|---|---|---|
| hash reads (`input["k"]`, 5 fields) | 45.5 (27%) | 46.2 (37%) | 67.0 (17%) | 67.3 (20%) |
| checks (type, constraints, missing/extra bookkeeping) | 45.9 (28%) | 45.8 (36%) | 190.0 (48%) | 190.9 (58%) |
| allocation, ivar sets, freeze | 35.5 (21%) | 31.1 (25%) | 72.6 (18%) | 64.0 (19%) |
| string copies (`dup.freeze`, 2 fields) | 39.1 (24%) | 3.1 (2%) | 65.9 (17%) | 9.4 (3%) |
| whole method | 166.0 | 126.3 | 395.5 | 331.7 |

**GC** (`GC.stat(:time)` over 5,000,000 calls), as a share of wall time:

| | YJIT | interpreter |
|---|---|---|
| mutable strings (3 objects per call) | 12.8% | 5.8% |
| frozen strings (1 object per call) | 9.5% | 3.6% |

GC is not a separate row of the ablation: benchmark-ips runs with GC on, so its cost is already
inside the rows that allocate (instance, copies).

**stackprof is not usable for this split**, and the script keeps its output only to show why:
- with GC samples counted, it reported ~96% GC and recorded about 5,500 samples where ~45,000
  were due: a sample taken during GC is recorded at once, but one taken in Ruby code waits for
  the next interrupt check, which YJIT-compiled loops rarely reach;
- with `ignore_gc: true`, 60–90% of the samples land on `Class#allocate`, the first interrupt
  check of each call.

**Reading it:**
- **YJIT:** the method is spread about evenly over reads, checks and building the instance.
  Mutable strings cost as much as allocating the instance (two copies), which is why frozen
  input (`JSON.parse(..., freeze: true)`) is 24% faster.
- **Interpreter:** the checks dominate: each `instance_of?` and comparison is a dispatched
  instruction.
- **Targets this suggests (not done):** nothing large is left on the Ruby side. Five Hash
  lookups and one allocation are the floor of this design, and they are ~60% under YJIT
  with frozen strings.

## Decisions measured on the way

- **Allocation route** (4.0.5, `allocate.__model_init(...)` vs `new(...)` with a positional or keyword
  `initialize`): same within error. Interpreter: 12.7M / 13.3M / 11.4M i/s; YJIT:
  26.2M / 24.7M / 26.7M. The model uses `allocate.__model_init` because it frees `new(**fields)` to be the
  validating constructor. Not measured on 3.3 / 3.4.
- **Reading keys:** `input.fetch(key, MISSING)` plus `MISSING.equal?` costs two C-function calls
  per field, one of them dynamic (not specialized by YJIT). `input[key]`, plus `key?` only when the
  value is `nil`, raised the frozen-strings valid case from 4.51M to 6.83M i/s under YJIT and
  from 2.22M to 2.90M in the interpreter.
- **Boolean text:** `downcase` allocated a String per coercion. An ASCII `casecmp` against the
  word lists allocates nothing and accepts the same words.

## Not measured yet

Ruby 3.3 and 3.4 benchmarks (the specs pass there, in Docker, with and without YJIT);
the inheritance profile (phase 5); `Any` and `Map` at all, and against dry-schema and plain Ruby; `validate_json` with `freeze: true` on the `Any` and `Map` profiles.

## History

Commits and phases named in this file are from the repository the gem was developed in before 0.1.0; this one starts
from a single commit with all of that work.

- Phase 1 (2026-10-21, single run): see git history of this file.
- Phase 2 as first built (2026-10-22, 3 rounds): the valid flat cases stayed where phase 1 had
  them (YJIT frozen strings 6.59M); the gate range was 0.85–1.15.
- Codegen audit (2026-10-22): moving every value into the private `MODEL_T` table on the class
  (and off the singleton class's `class << self` constant scope) raised YJIT frozen strings to
  7.26M and the gate range to 0.98–1.13. Routing key literals through the table too had cost
  ~20% (A/B: 7.6M → 6.0M), so keys stay literals of checked identifiers.
- Phase 3 (2026-10-22): the Array-of-Errors failure storage took flat invalid input from
  0.5–0.7x to 0.9–1.1x plain Ruby (YJIT strict invalid 2.02M → 4.62M); valid cases unchanged
  within noise.
- Phase 4 (2026-10-22): lists and the 1000-item profile; the IR refactor and `max_depth:` left
  the other cases where phase 3 had them (within noise).

## Code generator: ERB templates vs one emitter per type (2026-12-22)

Ruby 4.0.5, Apple M5. Both generate the same source, so calls cost the same. Medians of 9 processes per
version, interleaved, each the median of 200 to 300 classes.

| case | interp. before | interp. after | YJIT before | YJIT after |
|---|---|---|---|---|
| a class with 8 scalar fields | 901 µs | 767 µs | 784 µs | 639 µs |
| 6 fields: lists, maps, nested classes | 1,470 µs | 1,126 µs | 1,319 µs | 949 µs |
| the same, its methods for a casing | 2,769 µs | 2,083 µs | 2,535 µs | 1,801 µs |
| `TypeAdapter[List[Integer, gt: n]]` | 100 µs | 88 µs | 83 µs | 67 µs |

**The first two classes of a process** (medians of 41 processes): 7.2 → 1.5 ms in the interpreter, which no
longer loads and compiles templates; 21.9 → 25.9 ms with YJIT, which spends that time compiling the
generator itself. From about the fifth class on, the total is lower with YJIT too.

## Code generator: string building vs ERB templates (2026-10-22)

The ERB templates were replaced on 2026-12-22 (above).

`benchmarks/codegen.rb` (adornment-model only), Ruby 4.0.5, Apple M5. **Before:** the
compiler that built the source by appending strings. **After:** ERB templates filled from
views. Both produce byte-identical source (56 per-fixture golden files and the 576-class
golden pass), so the runtime rows measure the same generated code twice. 3 rounds,
before/after interleaved in each.

### Runtime (iterations per second, mean of 3 rounds ± sd; objects per call)

| case | interp. before | interp. after | Δ | YJIT before | YJIT after | Δ | objects before → after |
|---|---|---|---|---|---|---|---|
| flat valid validate | 2.25M ±2% | 2.28M ±1% | +1.3% | 6.98M ±2% | 6.84M ±0% | -2.0% | 1.0 |
| flat valid validate_json | 1.20M ±2% | 1.24M ±0% | +3.6% | 2.10M ±2% | 2.07M ±5% | -1.2% | 8.0 |
| flat valid new | 2.08M ±1% | 2.08M ±0% | +0.1% | 5.77M ±1% | 5.79M ±2% | +0.5% | 2.0 |
| flat invalid validate | 1.00M ±1% | 1.00M ±2% | -0.1% | 2.15M ±2% | 2.18M ±1% | +1.1% | 2.0 |
| flat invalid validate_json | 733.2k ±2% | 740.4k ±1% | +1.0% | 1.28M ±1% | 1.27M ±1% | -0.8% | 8.0 |
| flat invalid new | 328.4k ±3% | 331.4k ±1% | +0.9% | 480.8k ±2% | 482.0k ±1% | +0.3% | 29.0 |
| nested valid validate | 1.22M ±1% | 1.20M ±1% | -1.0% | 4.63M ±4% | 4.71M ±2% | +1.5% | 3.0 |
| nested valid validate_json | 811.5k ±1% | 818.3k ±1% | +0.8% | 1.49M ±2% | 1.48M ±2% | -0.6% | 14.0 |
| nested valid new | 1.13M ±2% | 1.12M ±1% | -1.0% | 4.00M ±3% | 4.07M ±1% | +1.7% | 4.0 |
| nested invalid validate | 929.9k ±1% | 936.9k ±1% | +0.8% | 3.09M ±3% | 3.12M ±0% | +0.9% | 8.0 |
| nested invalid validate_json | 705.7k ±4% | 716.1k ±1% | +1.5% | 1.41M ±1% | 1.41M ±1% | +0.1% | 15.0 |
| nested invalid new | 226.0k ±1% | 223.5k ±1% | -1.1% | 394.7k ±1% | 391.7k ±1% | -0.7% | 47.0 |
| recursive valid validate | 25.0k ±5% | 26.1k ±0% | +4.3% | 79.6k ±1% | 77.8k ±2% | -2.4% | 242.0 |
| recursive valid validate_json | 25.5k ±1% | 25.4k ±1% | -0.5% | 51.3k ±1% | 51.2k ±1% | -0.2% | 485.0 |
| recursive valid new | 25.2k ±1% | 25.7k ±0% | +2.1% | 79.9k ±0% | 80.1k ±1% | +0.2% | 243.0 |
| recursive invalid validate | 19.1k ±0% | 19.1k ±1% | +0.2% | 49.5k ±1% | 49.4k ±1% | -0.3% | 483.0 |
| recursive invalid validate_json | 18.6k ±1% | 18.4k ±4% | -1.1% | 36.1k ±1% | 35.4k ±2% | -1.9% | 726.0 |
| recursive invalid new | 4.7k ±1% | 4.8k ±1% | +1.6% | 9.2k ±5% | 9.4k ±0% | +2.2% | 2304.0 |
| array 1000 valid validate | 2.5k ±2% | 2.5k ±1% | +0.9% | 7.2k ±2% | 7.3k ±0% | +0.3% | 2002.0 |
| array 1000 valid validate_json | 2.4k ±1% | 2.4k ±1% | +0.1% | 4.6k ±1% | 4.6k ±1% | -0.2% | 4006.0 |
| array 1000 valid new | 2.5k ±2% | 2.5k ±1% | +0.7% | 7.4k ±1% | 7.3k ±1% | -1.6% | 2003.0 |
| array 1000 invalid validate | 2.2k ±1% | 2.3k ±1% | +0.3% | 7.1k ±1% | 7.0k ±1% | -1.2% | 3003.0 |
| array 1000 invalid validate_json | 2.1k ±0% | 2.1k ±2% | -1.7% | 4.4k ±1% | 4.4k ±1% | -0.4% | 5007.0 |
| array 1000 invalid new | 588 ±1% | 575 ±3% | -2.2% | 1.1k ±4% | 1.1k ±3% | +2.8% | 20011.0 |

### Compile and require (median of 5 per process, then the mean of 3 rounds)

| case | interp. before | interp. after | YJIT before | YJIT after |
|---|---|---|---|---|
| compile 1 | 0.9 ms / 1,781 obj | 0.9 ms / 2,356 obj | 1.5 ms / 1,911 obj | 1.6 ms / 2,494 obj |
| compile 50 | 42.4 ms / 92,814 obj | 45.0 ms / 121,805 obj | 40.6 ms / 102,517 obj | 45.0 ms / 130,554 obj |
| compile 500 | 457.6 ms / 918,525 obj | 484.3 ms / 1,205,756 obj | 426.6 ms / 1,015,153 obj | 457.8 ms / 1,292,388 obj |
| require | 4.6 ms / 5,616 obj | 9.1 ms / 10,596 obj | 4.5 ms / 5,618 obj | 11.5 ms / 10,598 obj |

### Experiment: trusted `__model_json_str` vs `__model_validate_str` on the same JSON.parse output (after)

| case | interp. validate_str | interp. json_str | gain | YJIT validate_str | YJIT json_str | gain |
|---|---|---|---|---|---|---|
| flat valid | 2.28M | 2.87M | +26% | 7.15M | 7.75M | +8% |
| flat invalid | 997.0k | 1.10M | +10% | 2.17M | 2.21M | +2% |
| nested valid | 1.21M | 1.67M | +39% | 4.75M | 5.38M | +13% |
| nested invalid | 933.9k | 1.12M | +20% | 3.07M | 3.17M | +3% |
| recursive valid | 24.6k | 33.3k | +35% | 78.7k | 87.7k | +12% |
| recursive invalid | 19.1k | 22.7k | +19% | 48.3k | 51.1k | +6% |
| array 1000 valid | 2.7k | 3.4k | +27% | 8.3k | 8.9k | +8% |
| array 1000 invalid | 2.3k | 2.6k | +16% | 6.9k | 7.4k | +7% |

- **Runtime:** unchanged. Every Δ is within a few percent and goes both ways. The two cases
  over 3% in this run were faster after, and were re-run five rounds interleaved: flat valid
  `validate_json` −0.1%, recursive valid `validate` 0.0%. Objects per call are identical in
  every case.
- **Compile:** about 6–11% slower and about 30% more objects. The views (`Data` instances)
  and ERB's output buffers are new work, paid once per class.
- **require:** about 4.6 ms → 9–11.5 ms. The 11 templates are parsed and compiled into
  `Renderer` methods when the gem loads.
- **Experiment:** what the trusted `__model_json_*` variants save over running
  `__model_validate_*` on the same parsed document. Gains: +10% to +39% in the interpreter,
  +2% to +13% under YJIT; the largest are on valid input (the entry guard, String exactness
  checks and instance guards skipped). For the whole `validate_json` call, JSON.parse
  dominates (see "validate_json" above). No change made; this is for the decision on keeping
  them.

## Security: `pattern:` timeouts (2026-10-23)

The CHANGELOG's security entry: every `pattern:` check became one test,
`!(m0 = begin; re.match?(v0); rescue ::Regexp::TimeoutError; end)`, with the recorded error
chosen by `m0.nil?`. Profile `patterns` in `codegen.rb` (two String fields with `pattern:`).
Ruby 4.0.5 (arm64-darwin25). Five rounds interleaved per process: before (the lib without the
fix), after, and before again (A/A, the noise of the comparison), `TIME=2`. Cells: the median
of the five rounds, as a ratio to before (range of the per-round ratios); objects per call are
identical before and after in every case.

| JIT | case | before | A/A | after |
|---|---|---|---|---|
| interpreter | valid validate | 2.23M | 1.003 (0.99–1.02) | 0.993 (0.96–1.00) |
| interpreter | valid validate_json | 1.44M | 0.990 (0.98–1.00) | 0.985 (0.97–0.99) |
| interpreter | valid new | 2.03M | 0.999 (0.99–1.02) | 0.995 (0.98–1.02) |
| interpreter | invalid validate | 2.63M | 1.004 (0.99–1.03) | 0.985 (0.95–1.00) |
| interpreter | invalid validate_json | 1.74M | 0.991 (0.98–1.02) | 0.988 (0.95–1.02) |
| interpreter | invalid new | 0.64M | 0.992 (0.97–1.02) | 0.997 (0.99–1.02) |
| YJIT | valid validate | 4.80M | 1.003 (0.99–1.27) | 1.009 (0.99–1.26) |
| YJIT | valid validate_json | 2.36M | 1.005 (0.99–1.15) | 0.989 (0.92–1.13) |
| YJIT | valid new | 4.17M | 0.995 (0.95–1.31) | 0.997 (0.99–1.29) |
| YJIT | invalid validate | 7.02M | 1.016 (1.00–1.34) | 1.003 (0.98–1.31) |
| YJIT | invalid validate_json | 3.15M | 1.002 (0.99–1.19) | 0.993 (0.98–1.20) |
| YJIT | invalid new | 0.90M | 1.009 (0.96–1.20) | 1.017 (0.97–1.16) |

- **After:** every median within 1.5% of before, inside the A/A spread. The YJIT ranges above
  1.1 come from one slow "before" round, not from the change.
- **Rejected shapes** (same profile, five interleaved rounds, an earlier run):
  - Two checks, `(m0 = begin … end).nil?` then `!m0`: a matching value pays a second test.
    Interpreter medians 0.959–0.998 (two below 0.97); YJIT 0.980–1.013.
  - A helper, `MODEL_PATTERN.check(re, v)` returning nil on timeout, with the same two checks:
    one more call per check. Interpreter 0.921–0.981; YJIT 0.959–1.001.

## `pattern_timeout:` and the declaration location (2026-10-23)

`Field(...)` now records where it was declared ("path:line", for the warning of a `pattern:`
that can backtrack with no time limit), and compiling checks each `pattern:` with
`Regexp.linear_time?`. The generated source is byte-identical. Ruby 4.0.5 (arm64-darwin25),
five rounds interleaved per process, each the median of 5 in-process repetitions:

- **define 500**: defining 500 classes of the flat profile (five `Field`s with readers, one
  `pattern:`), uncompiled (a scratch script; the location is captured here).
- **compile 500**: `codegen.rb compile`, 500 fresh classes of every profile, only
  `__model_compile!` timed.

Cells: median ms (range of the rounds) / objects.

| JIT | case | before | scan of 16 frames | one-frame read (committed) |
|---|---|---|---|---|
| interpreter | define 500 | 18.8 (18.8–19.0) / 126k | 23.9 (23.9–24.6) / 170k, +27% | 22.1 (21.7–22.3) / 147k, +18% |
| interpreter | compile 500 | 504 (498–520) / 1631k | 509 (503–511) / 1631k, +1.0% | 510 (502–516) / 1631k, +1.1% |
| YJIT | define 500 | 320 (314–331) / 122k | 329 (315–347) / 165k, +2.9% | 330 (325–339) / 142k, +3.0% |
| YJIT | compile 500 | 469 (461–478) / 1752k | 479 (467–485) / 1752k, +2.1% | 469 (461–483) / 1752k, 0.0% |

- **define:** the location costs about 1.3 µs and 8 objects per `Field` (3.3 ms per 500
  classes, interpreter). The committed read takes the user's frame with two one-frame
  `caller_locations(n, 1)` calls (the frame and the one below it, to check it is core's
  declaration method), falling back to a scan of 16 frames for any other path (`Field.new`
  called directly). On 3.3.12, 3.4.11 and 4.0.5 the fast path is taken (counted with a
  TracePoint). YJIT's define time is dominated by compiling each new class body, the same in
  every variant.
- **compile:** within the spread of the rounds (`Regexp.linear_time?` once per pattern).

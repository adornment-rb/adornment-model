# Failure storage: Array of path-carrying Errors (proposal, decide before phase 3)

Status: **adopted** at the start of phase 3 (2026-10-22). The section "As built" at the end
records what the implementation measured; the rest is the proposal as it was decided.

## Today (phase 1)

Generated code writes `(errors ||= {})[P0_id] = E0_id_gt`. `Failure#errors` is that frozen Hash,
`{[:id] => Issue}`. Every failing field costs one Hash insert with an Array key, and
`Array#hash` makes that ~4.5x a Symbol-key insert (BENCHMARKS.md). That is most of why invalid
input runs at 0.4–0.7x the hand-written validator.

## Proposal

**Generated code** appends precompiled, frozen `Error` objects that already know their path:

```ruby
(errors ||= []) << E0_id_gt   # E0_id_gt = Error.new([:id].freeze, :gt, "must be greater than 0")
...
return FAILURE.new(errors) if errors
```

**Records:**

- `Error`: `path` (frozen Array), `code` (Symbol), `message` (frozen String); frozen. It replaces
  `Issue`. Top-level errors are compile-time constants, so a failing flat field allocates
  nothing.
- `Failure`: frozen, holds `@nodes`, the Array the generated code built.

**Public API:**

| method | returns | cost |
|---|---|---|
| `failure.errors` | frozen `Array<Error>` with full paths, in input order | flat: the stored Array itself, free; with nested nodes: flattened on each call |
| `failure.to_h` | `{path => Error}`, the first error per path (a field's own error beats an extra-key error at the same path) | built on each call |
| `failure.messages` | `["address.zip: must match /\A\d{5}\z/", ...]` | built on each call |

`Failure` stays frozen, so nothing is memoized. Callers that need the Hash call `to_h` once.
Pydantic exposes the same shape: `errors()` is a list of dicts with `loc`, and nothing is keyed
by path.

### Nested and array prefixing (phases 3 and 4)

The prefix is attached lazily: one node per failing nested object or array item, and full paths
are built only when someone reads them.

```ruby
# nested DTO field
v4 = ::Address.__model_validate_str(v4)
if v4.instance_of?(FAILURE)
  (errors ||= []) << NESTED.new(:address, nil, v4)   # 1 object, however many errors inside
  v4 = nil
end

# array of nested DTOs, item i failed
(errors ||= []) << NESTED.new(:items, i, item_failure)       # 1 object per failing item

# array of scalars, item i is not a String: a precompiled item error with relative path []
(errors ||= []) << NESTED.new(:tags, i, E3_tags_item_type)   # 1 object per failing item

# undeclared key under extra: :forbid
(errors ||= []) << EXTRA_KEY.new(key)                         # path [key] built when read
```

`Failure#errors` walks the nodes depth-first and builds each nested error as
`Error.new([*prefix, *inner.path], code, message)`. The generated code never builds a path or an
Error on the failure path. A `Failure` with no nested nodes (every flat DTO) returns `@nodes`
as it is.

The eager alternative, prefixing every inner error as the parent sees it, allocates two objects
per inner error (path + Error) at every nesting level. The current Hash allocates one path per
inner error and pays the Array-key hash.

## Measurements

Ruby 4.0.5, arm64-darwin25 (Apple M5), 3 rounds of benchmark-ips (1 s each), mean ± standard
deviation across rounds. The prototypes rewrite the generated flat source (scratch scripts,
not in the repo).

### Flat profile, invalid input (i/s, objects per call)

| case | interpreter: Hash | Array | Array + `to_h` | YJIT: Hash | Array | Array + `to_h` |
|---|---|---|---|---|---|---|
| lax, 5 fields fail | 0.80M ±5% (2) | 1.23M ±2% (2) **1.53x** | 0.56M ±2% 0.69x | 1.13M ±8% (2) | 2.14M ±1% (2) **1.89x** | 0.77M ±5% 0.68x |
| strict, 4 fields fail | 1.35M ±1% (2) | 2.36M ±4% (2) **1.75x** | 0.83M ±3% 0.61x | 1.91M ±1% (2) | 4.36M ±1% (2) **2.28x** | 1.17M ±1% 0.61x |
| lax, 1 field fails | 2.28M ±6% (2) | 2.89M ±5% (2) **1.27x** | 1.96M ±4% 0.86x | 4.21M ±2% (2) | 6.66M ±2% (2) **1.58x** | 3.87M ±2% 0.92x |
| lax, 1 field fails + 1 extra key | 1.09M ±4% (3) | 1.44M ±1% (5) **1.32x** | 0.81M ±28% 0.75x | 1.54M ±3% (3) | 2.41M ±2% (5) **1.57x** | 1.37M ±7% 0.89x |

Under YJIT, "strict, 4 fields fail" with the Array (4.36M) is at plain Ruby's 4.51M from the
phase-1 table; the Hash version is at 0.4x of it. The extra-key row's 5 objects come from the
prototype building `Error.new([key].freeze, ...)` eagerly. A lazy `EXTRA_KEY` node should make
it 3 (the Array, the node, the Failure), the same as the Hash; that count is derived, not
measured.

### Prefixing: 1000 array items, each failing 2 fields (i/s, objects per call)

| strategy | objects | interpreter | YJIT |
|---|---|---|---|
| Hash, prefixed path keys (today's design carried to arrays) | 2,001 | 2.9k | 3.7k |
| eager list (prefixed Error per inner error) | 4,001 | 3.9k | 7.9k |
| lazy nodes | 1,001 | 14.9k | 37.6k |
| lazy nodes + flattening every error | 6,003 | 2.4k | 5.3k |

The prototype's flattening is naive (`[*prefix, key, index]` per node, `[*prefix, *path]` per
error). Building each prefix once per node would cut its 6,003 objects to about 4,000.

## Trade-off

- **Faster:** validation that fails, which is the code the generator owns: 1.3–2.3x on flat input,
  up to ~10x for large failing arrays. Asking `failure?`, the first error, or iterating `errors`
  of a flat failure costs nothing more.
- **Slower:** callers that always convert to the path Hash. `to_h` on a flat failure makes the
  whole thing 0.6–0.9x of today. The work is the same Array-key hashing, moved from the generator
  to the caller, plus one more pass.
- **API change:** `Failure#errors` becomes an Array (today a Hash). Phase 1 is unreleased, so
  nothing depends on it yet. `to_h` gives the old shape.

## Recommendation

Adopt it at the start of phase 3, before nested DTOs exist:

- rename `Issue` to `Error` and give it its path;
- add `NESTED` / `EXTRA_KEY` nodes and lazy flattening;
- `Failure#errors` returns an Array, `Failure#to_h` the path Hash;
- re-measure the flat invalid cases and the array profile against this file's numbers.

Your call: adopt (recommended), keep the Hash, or adopt the flat Array with eager prefixing
(simpler `Failure`, slower nested failures).

## As built (phase 3)

- `Adornment::Model::Error`: `path`, `code`, `message`, frozen. A record, not an exception;
  `to_h` gives `{ path:, code:, message: }` and `to_s` gives `"address.zip: must match ..."`.
- `Failure#errors` is an Array<Error> and the primary API; `to_h`, `messages`.
- Nodes `Nested(prefix, index, inner)` and `ExtraKey(key)` are plain frozen classes:
  `Data.new` with positional arguments measured 3 objects, a plain class 1.
- Order: fields as declared (a nested field's errors at its place), then undeclared keys in
  input order. The randomized spec compares this exact list against the reference interpreter.
- A field's own error and an undeclared key spelled like it (`:id` beside `id` under
  `keys: :string`) are both in the list; `to_h` keeps the first, the field's.

Measured (A/B against the Hash storage commit, flat profile, 3 alternating runs each):

| case | interpreter: Hash → Array | YJIT: Hash → Array |
|---|---|---|
| lax invalid (5 fields fail) | 0.81M → 1.21M (1.5x) | 1.24M → 2.30M (1.85x) |
| strict invalid (4 fields fail) | 1.32M → 2.40M (1.8x) | 2.09M → 4.83M (2.3x) |

Allocations are unchanged for flat failures (the Array and the Failure: 2). A three-level
failure allocates one Array and one `Nested` per failing level plus the Failures: 8 objects for
the allocation spec's case, whatever the number of errors.

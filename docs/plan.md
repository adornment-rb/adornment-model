# Plan: pending and future work

What is decided but not done, and what a change elsewhere requires of the engines.

## Native engine (adornment-model-native)

Experimental, unreleased. Since 2026-10-24 it supports every IR feature (`SUPPORTS ==
IR::FEATURES`, IR version 6), runs the whole conformance suite and a differential fuzz against
the code generator (its README). When the IR changes, it changes with the other engines:

- `Native::Lowering` reads every IR node kind; a new kind or key needs a lowering and a Rust
  validator (`ext/adornment_model_native/src/validators/`), and `IR_VERSIONS` its new version.
- It calls this gem's Ruby code where that code is the definition of a step (lax coercers,
  `Frozen.copy`, `Validators.run`/`at`, `Extra.forbid`, `Map.keys`/`values`/`reusable?`/`at`,
  `Failure`, `Nested`): renaming or changing one of them changes it too (its `callbacks.rs`).
- Error types come from `Messages.type_code`'s rule, rewritten in Rust (`coercion.rs`): a change
  to the rule changes both.

## Next

1. The benchmark gate: `AFTER=<HEAD>` against 7c1f53d (`Optional[T]`), with the information-only
   Any and Map profiles.
2. The public API freeze, with the error contract: Pydantic v2 error types and messages, and
   `ctx` and `input` on every error (`Error#to_h` as Pydantic's `type, loc, msg, input, ctx`).
   Pinned by spec/api_snapshot_spec.rb: `extra:` defaults to `:ignore`, `to_h` keys by Symbol.

`Optional[T]` (IR version 4), `Any` (version 5) and `Map` (version 6) are done.

Measured first, reported before any change: `validate_json` parsing with `freeze: true`
(allocations and speed on every JSON profile against today).

## After 0.1.0

Each started only when asked:

- Model-level validators (`ValidatesModel`, after).
- Before-mode validators.

## Benchmarks

- A nested-list profile (lists of lists, `Optional` items), for information.
- The `:plain` engine column of `run.rb` and `ENGINE=plain` of the gate (night runs).

## Opt-in, not designed: which fields were set

`fields_set` / `to_h(only_set: true)` (Pydantic's `model_fields_set`, `exclude_unset`): telling
a field the input gave (nil included) from one that took its default. Instances do not record it
today; it would cost every instance, so it would be opt-in per class.

## 0.2: API support (additive, after 0.1.0)

What adornment-api needs from this gem (from the gap analysis of
2026-10-23). Every item adds API; none changes 0.1.0 behavior. The error contract (Pydantic
error types, `ctx`, `input`) is not here: it is part of 0.1.0.

adornment-api switched on 2026-10-24. Done for it: `json_schema` (with the generator's prefix and
namer) and the standalone type adapter (`TypeAdapter`). adornment-api reads application objects
for outputs itself (its `Reader`: declared readers only, through the IR), so `from_object` is
still open here, with `from:` and `computed:` (not supported by adornment-api now), field
metadata, `dump(mode: :json)` and forward references (adornment-api's recursive models reopen
their class).

- **`json_schema`**: a class's JSON Schema in two modes, `:input` (what `validate` accepts:
  fields with a default are not required) and `:output` (what `to_h` gives: every field
  required). Nested classes under `$defs` with `$ref`s, so recursion terminates; a custom ref
  namer and prefix, so adornment-api can put them in OpenAPI components
  (`#/components/schemas/...`) and name a class's two schemas apart when they differ. Types map
  as `List[...]` → `array`, `Map[...]` → `object` + `additionalProperties` (+ `propertyNames`
  for `Key[...]`), `Optional[T]` → `anyOf [T, null]`, `Any` → `{}`; constraints from the IR
  (`min_items` → `minItems`, `pattern` → its source).
- **`from_object`**: an instance built from an application object (a record, a Struct) by
  calling its public zero-argument readers, never enumerating attributes; a Hash reads keys.
  `Field T, from: :unit_price` reads another name (the field's own name stays the one dumped);
  `computed: true` fields are output only, the value of the class's own reader, validated and
  kept. Builds on the IR; not a new validation path for Hash input.
- **A standalone type adapter** for a lone type (`TypeAdapter[List[Integer, gt: 0]]`, Pydantic's
  `TypeAdapter`): validate one value with the same checks, codes and messages as a field, and
  give its JSON Schema. adornment-api uses it for query, header, cookie and path parameters
  instead of reaching into the engines.
- **Field metadata**: `description:`, `title:`, `examples:`, `deprecated:`, `json_schema_extra:`
  on `Field` (and on `List[...]`/`Map[...]` items where the schema has a place for them). In the
  IR and the JSON Schema only; validation ignores them.
- **`dump(mode: :json)`**: a JSON-ready dump (String keys, values JSON can encode). An `Any`
  value that JSON cannot represent (an object, NaN, Infinity, a Symbol) is an error naming its
  path, not a silent `to_s`. `to_h` stays as it is (Symbol keys, values as stored).
- **Forward references**: a type given as `-> { Tree }` (or `List[-> { Comment }]`), resolved
  once at compilation, for classes that refer to each other before both are defined.
  Reopening a class (what works today) stays valid.

Still open: what adornment-orm needs (a stable, documented subset of the IR, docs/ir.md,
versioned like the IR, is the likely base for both gems).

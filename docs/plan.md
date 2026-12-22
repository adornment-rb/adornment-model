# Plan: pending and future work

What is decided but not done, and what a change elsewhere requires of the engines.

## JSON reader (adornment-model-native)

Experimental, unreleased. Since 2026-12-22 it is no engine: it reads the text of `validate_json` in Rust and
gives up on anything it is not sure about (`lib/adornment/model/json_reader.rb`). When the IR changes:

- `Native::Plan` reads the IR's node kinds. A scalar kind or constraint it does not know goes to this gem's own
  validator. Anything new on a list, a map, a field or a class has to be added there, or refused.
- It uses `Engine.value_validator`, `IR.key`, `Temporal::KINDS` and `Failure`: renaming one changes it too.

## Next release (after 0.2.0)

Found while measuring 0.2.0 (2026-12-23, Ruby 4.0.5, Apple M5). Nothing here changes a result.

1. **Boolean text, faster.** In lax mode the text of a Boolean field is compared with the 12 accepted words one by
   one, so text that is none of them costs the most: a third to a half of the time of an invalid input with such a
   field.
   - Wanted: the same words accepted, in any ASCII case and also from a String subclass, and everything else refused
     as now (non-ASCII letters that fold to ASCII ones, broken UTF-8, UTF-16, a line break after the word).
   - A trial with one regular expression each for true and false took the "defaults lax invalid" case from 1112 to
     697 ns, and from 571 to 296 ns with YJIT; text that is accepted took the same time.
   - Done when the conformance suite covers the cases above for every engine, the golden file has not changed, and
     `REUSE=1 ruby benchmarks/run.rb` shows the gain and no slower case.
   - The four words added after the run of 2026-10-23 are about two thirds of what invalid lax input lost since
     then. Find the rest.
2. **Speed with YJIT that depends on earlier input.** Some calls stay slower when the class was first used with
   other input: `:rules` with defaults used takes 108 ns alone and 196 ns after inputs that gave every field, and
   some rows of `benchmarks/json.rb` change with their order. An application sees such mixed input, so find the
   cause first. A likely one, seen before in `validate_attributes`: a constant that is first read in a branch which
   runs only after YJIT compiled the method. Then either fix it, or say in BENCHMARKS.md what it costs; and measure
   every input of `json.rb` in a process of its own.
3. **`:rules`, invalid input.** Five wrong values in strict mode take 1079 ns against codegen's 581 (342 against 240
   with YJIT). Profile it, and keep the rules as readable as they are.

## Next

The public API freeze, with the error contract: error types and messages, and `ctx` and `input` on every error
(`Error#to_h` as `type, loc, msg, input, ctx`). Pinned by spec/api_snapshot_spec.rb: `extra:` defaults to `:ignore`,
`to_h` keys by Symbol.

`Optional[T]` (IR version 4), `Any` (version 5) and `Map` (version 6) are done.

Measured first, reported before any change: `validate_json` parsing with `freeze: true`
(allocations and speed on every JSON profile against today).

## After 0.1.0

Each started only when asked:

- Model-level validators (`ValidatesModel`, after).
- Before-mode validators.

## Benchmarks

- `Any` and `Map` profiles in `compare.rb`.
- A nested-list profile (lists of lists, `Optional` items), for information.

## Opt-in, not designed: which fields were set

`fields_set` / `to_h(only_set: true)`: telling
a field the input gave (nil included) from one that took its default. Instances do not record it
today; it would cost every instance, so it would be opt-in per class.

## API support (additive, after 0.1.0)

What adornment-api needs from this gem (from the gap analysis of
2026-10-23). Every item adds API; none changes 0.1.0 behavior. The error contract (error
types, `ctx`, `input`) is not here: it is part of 0.1.0.

adornment-api switched on 2026-10-24. Done for it: `json_schema` (with the generator's prefix and
namer) and the standalone type adapter (`TypeAdapter`). Done in 0.2.0: `validate_attributes`, which
reads an application object; adornment-api 0.1 still reads them itself (its `Reader`). Open here:
`from:` and `computed:` (not supported by adornment-api now), field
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
- **`from_object`** (done as `validate_attributes`, but for the two options): an instance built from an
  application object (a record, a Struct) by calling its public zero-argument readers, never
  enumerating attributes; a Hash reads keys.
  `Field T, from: :unit_price` reads another name (the field's own name stays the one dumped);
  `computed: true` fields are output only, the value of the class's own reader, validated and
  kept. Builds on the IR; not a new validation path for Hash input.
- **A standalone type adapter** for a lone type (`TypeAdapter[List[Integer, gt: 0]]`): validate one value with the same checks, codes and messages as a field, and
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

# Plan: pending and future work

What is decided but not done, and what a change elsewhere requires of the engines.

## JSON reader (adornment-model-native)

Experimental, unreleased. Since 2026-12-22 it is no engine: it reads the text of `validate_json` in Rust and
gives up on anything it is not sure about (`lib/adornment/model/json_reader.rb`). When the IR changes:

- `Native::Plan` reads the IR's node kinds. A scalar kind or constraint it does not know goes to this gem's own
  validator. Anything new on a list, a map, a field or a class has to be added there, or refused.
- It uses `Engine.value_validator`, `IR.key`, `Temporal::KINDS` and `Failure`: renaming one changes it too.

## Next release (after 0.2.1)

Found while measuring 0.2.0 (2026-12-23, Ruby 4.0.5, Apple M5). Nothing here changes a result.

1. **Boolean text, faster.** Done on 2026-12-23: one lookup in a table of the 82 spellings (`Coerce::BOOLEAN_TEXT`).
   Open from it: the four words added after the run of 2026-10-23 were about two thirds of what invalid lax input
   lost since then. Find the rest.
2. **Speed with YJIT that depends on earlier input.** Some calls stay slower when the class was first used with
   other input: `:rules` with defaults used takes 108 ns alone and 196 ns after inputs that gave every field, and
   some rows of `benchmarks/json.rb` change with their order. An application sees such mixed input, so find the
   cause first. A likely one, seen before in `validate_attributes`: a constant that is first read in a branch which
   runs only after YJIT compiled the method. Then either fix it, or say in BENCHMARKS.md what it costs; and measure
   every input of `json.rb` in a process of its own.
3. **`:rules`, invalid input.** Done as far as rule objects go (0.2.1): four wrong values in strict mode run at
   0.69 of codegen's speed, from 0.45 (0.82 with YJIT, from 0.57). What is left is the call of the rule, the test
   of what it returned and the call that adds the error, where codegen has the lines in its method; and errors in
   a nested class, at 0.73 with and without YJIT. See "Making `:rules` the default" below.

From the audit of 2026-12-23 (reports/adornment-model-audit.md in the monorepo):

4. **`:rules` and `:plain` in a Fiber at `max_depth: 256`.** A map of the class reaches 235 levels on `:rules`, a
   list of maps 157, the same with custom validators 174; `:plain` reaches 119 to 188. Codegen reaches 256. Done when
   the conformance suite's Fiber example covers a map, a list of maps and validators, and passes on every engine.
5. **`==`, `hash` and `inspect` of an instance nested deeper than about 130 in a Fiber** overflow its stack
   (`hash` at 136, `inspect` at 173, `==` at 176).
6. **Deeply nested frozen containers in an `Any`.** `Ractor.shareable?` walks them to the end before the depth is
   counted, and overflows the stack on 200,000 levels. No parser gives such input by default. A rescue of the
   overflow is not reliable: a test of it killed the test process (SIGILL) under a TracePoint.
7. **Whitespace around Time and Date text** (`"2024-01-01\n"` is accepted, `" 2024-01-01"` is not), and **text of
   millions of digits** for an Integer field (0.22 s per million digits, as `JSON.parse` takes for a number): decide.

## Making `:rules` the default

Asked for on 2026-12-23, and not done: two things do not hold yet. `benchmarks/check_rules.rb` and the conformance
suite say when they do.

1. **Speed in the interpreter.** The target was 0.85 times codegen's speed on every case. With YJIT every case is
   at 0.82 or above but errors in a nested class (0.74). In the interpreter, input that is refused or converted
   is at 0.69 to 0.8: one Ruby method call
   for each such value, which no change inside the rules removes. What would: printing the type error of a strict
   scalar into the generated method, as codegen does. That makes the method longer for every field, so it is a
   decision, not a fix.
2. **Depth in a Fiber at `max_depth: 256`** (item 4 above). Codegen reads every shape 256 levels deep in a Fiber's
   stack. `:rules` reads a class in a field or a list 256 deep, in a map 236, in a list of maps 158, and 139 with a
   validator on each item: a rule is a frame of the stack. All shapes pass at the default 64 (conformance suite,
   "whatever holds the class").

Then, as the audit's proposal says: adornment-api's suite on `:rules`; the specs tied to codegen's layout moved or
dropped; `Codegen::Literal` moved to a shared place.

## Less generated text in `:rules`

Asked for on 2026-12-23, and put off until after 0.2.1: the engine's generated method is as 0.2.0 had it. Two
attempts were built and measured that day, and neither is in the gem. Both are kept in the monorepo, next to
this gem's folder.

1. **One form for the lines that read a value** (`adornment-model-rules-rewrite-2026-12-23.tar.gz`): a
   condition, the lines under it, the rule for the rest; a list of a class and the stubs not generated. The
   same speed as this release on most input, faster on a value refused by `in:` (0.93 of codegen against 0.60)
   and on errors two classes down (0.81 against 0.74). It was 48 code lines longer (821 against 773), all of them in
   the generator.
2. **A tree of objects, and no generated text** (`adornment-model-tree-engine-2026-12-23.tar.gz`,
   `engine: :tree`, 479 code lines): every field is an object with an `apply`, and one loop reads a class. It
   passes the conformance suite. Against codegen: valid classes 0.42 to 0.47 of its speed in the interpreter
   and 0.40 to 0.54 with YJIT, refused or converted input 0.49 to 0.65, lists and maps of scalars 0.53 to 0.75.
   It is 1.5 to 2.1 times as fast as `:plain`, and compiles 600 classes in 201 ms where codegen takes 476.

What is decided: the refactoring comes after this release. What is not: whether the tree engine replaces
`:plain` as the engine without generated code.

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

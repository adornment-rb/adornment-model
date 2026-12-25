# Plan

What is still to be implemented. What is done is in the CHANGELOG.

## Next release

Checked again on 2026-12-25 (Ruby 4.0.5, Apple M5; the depths in Docker too: Ruby 3.3.14, 3.4.13 and 4.0.10, arm64
Linux). Nothing here changes a result.

1. **`:rules`, invalid input.** See "Making `:rules` the default" below.
2. **Recursive classes in a Fiber at `max_depth: 256`.** All shapes pass at the default 64 on every engine. How many
   levels `validate` reads at most (the same on macOS and Linux, on every Ruby):

   | what holds the class | codegen | `:rules` | `:plain` |
   |---|---|---|---|
   | a field | 256 | 256 | 256 |
   | a list | 256 | 256 | 189 |
   | a map | 256 | 256 | 166 |
   | a list of maps | 256 | 211 | 118 |
   | a list, a map or a list of maps, with a validator on each item | 256 | 242, 232, 154 | 188, 165, 118 |

   `validate_to_h` reaches the same but for a map with validators (220 on codegen and `:rules`) and a list of maps
   with validators (149, and 144 with YJIT). More is not to be had cheaply: each rule on the way is a frame of the
   stack, and the ones that could be merged are. Reading on in a new Fiber was thought of and dropped: a custom
   validator would find other `Thread.current[]` values there. Decide whether the README's advice is enough.
3. **`==`, `hash` and `inspect` of a deeply nested instance in a Fiber.** Each level is a call from Ruby to C and
   back, and they overflow the Fiber's machine stack. A list of maps is the first to: at 105 to 139 levels, by the
   Ruby; a list at 151 to 211. Usually that is a `SystemStackError`; Ruby 3.4 with YJIT on Linux ended the process
   (`hash` and `==`). `RUBY_FIBER_MACHINE_STACK_SIZE=2097152` is enough for 256 (README). A fix would walk the
   instances without recursion.
4. **YJIT and what ran before, in smaller parts.** A constant in code that YJIT compiles before it ever ran keeps
   that code slow ({Codegen::Emitter} says where it may stand, and spec/late_use_spec.rb watches it). What was left
   when that was fixed: the second member of an `AnyOf` in a field, first given late, takes 1.14 times as long on
   codegen; and on Ruby 3.4 a map is now and then (twice in nine runs) at about 1.5 times. Why YJIT does not
   compile the code again is not known, and the behaviour is not reported to Ruby.
5. **Frozen objects in an `Any`, one inside the other** (a Struct in a Struct, in a frozen list): `max_depth:` counts
   Arrays, Hashes and Sets, and Ruby walks the objects to the end when it tells whether the list is deeply frozen.
   1,000 are fine in a Fiber, 20,000 overflow its stack. Only Ruby code makes such a value.

## Making `:rules` the default

Asked for on 2026-12-23, and not done: two things do not hold yet. `benchmarks/check_rules.rb` and the conformance
suite say when they do.

1. **Speed.** The target was 0.85 times codegen's speed on every case, and rule objects do not reach it. With YJIT
   every case is at about 0.8 or above but errors in a nested class (0.73). In the interpreter, input that is refused or
   converted is at 0.67 to 0.79 (the gate's limit there is 0.65): what is left is the call of the rule, the test of
   what it returned and the call that adds the error, where codegen has the lines in its method. (Four wrong values in
   strict mode are at the limit itself: 0.64 to 0.69, so the gate fails now and then.)

   **Lists of lists or maps, and of a class that may be nil**, are slower on input that is valid as given, for each
   item is a call of its rule (`FastCheck#items` has no condition for them). In the interpreter and with YJIT: ten
   lists of ten Integers 0.57 and 0.75, the same in a map 0.65 and 0.77, 100 objects of a class that may be nil 0.72
   and 0.86. A list of Strings of which half are nil is at 0.74 and 0.80. The gate has
   them since 2026-12-25 with a limit of their own (0.5 and 0.65). It has no map whose values may be nil: each is a
   call of its rule too, and 100 Integers of which half are nil are at 0.71 and 0.79. `FastCheck#entries` could take
   nil as `items` does.

   Printing the type error of a strict scalar into the method was tried on 2026-12-25 (five more lines for each
   such field): four wrong values in strict mode went from 0.65 to 0.80, 0.82 to 0.90 with YJIT, and valid input
   stayed as it was. Lax mode gained nothing (0.73), for its coercer has to be called. So either the target is lower
   for input that is refused, or `:rules` stays the engine one chooses. Decide.
2. **Depth in a Fiber at `max_depth: 256`** (item 2 above): all but a list of maps, and items with validators. All
   shapes pass at the default 64 (conformance suite, "whatever holds the class").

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

## API support

What adornment-api could use from this gem (the gap analysis of 2026-10-23). Every item adds API.

- **`from:` and `computed:`**, for `validate_attributes`. `Field T, from: :unit_price` reads another name (the
  field's own name stays the one dumped); `computed: true` fields are output only, the value of the class's own
  reader, validated and kept.
- **`dump(mode: :json)`**: a JSON-ready dump (String keys, values JSON can encode). An `Any`
  value that JSON cannot represent (an object, NaN, Infinity, a Symbol) is an error naming its
  path, not a silent `to_s`. `to_h` stays as it is (Symbol keys, values as stored).
- **Forward references**: a type given as `-> { Tree }` (or `List[-> { Comment }]`), resolved
  once at compilation, for classes that refer to each other before both are defined.
  Reopening a class (what works today) stays valid.

Also open: what adornment-orm needs (a stable, documented subset of the IR, docs/ir.md,
versioned like the IR, is the likely base for both gems).

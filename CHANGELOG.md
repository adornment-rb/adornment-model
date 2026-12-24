# Changelog

## 0.2.2 (2026-12-24)

- `Field` takes `title:`, `description:`, `examples:` and `deprecated:`, and `Adornment::Model[...]` takes a
  `description:` of the class. They are in the JSON Schema, in both modes, and in `Klass.schema` (the IR, whose
  version stays 9). Nothing else reads them: validation, `to_h`, errors and the generated methods are as they were.
  On a Time or Date with a `format:`, they replace the generated description and examples.
- A misspelt keyword on an `Any` field is an "unknown keyword" with the one that was meant, as on any other type. It
  was "Any has no constraints".
- Fixed: `json_schema` raised a `JSON::GeneratorError` or `JSON::NestingError` for a class with a default that JSON
  cannot write: an `Any` with text that is not valid UTF-8, or nested deeper than 100 levels. Such a default is left
  out, as any other that JSON cannot hold.
- `TypeAdapter[Integer, default: 1]` and `key:` are a `DefinitionError`. Both were accepted and did nothing. A built
  `Field` that has them is taken as before.

## 0.2.1 (2026-12-23)

- Fixed: `json_schema` copied a `pattern:` that ECMA-262 reads differently, or not at all: `/\Aab\h+\z/` was
  `^ab\h+$`, and `/\Aab\z/i` was `^ab$`, which refuses the `AB` that `validate` accepts. What ECMA-262 can say is
  now written its way (`\h` as `[0-9a-fA-F]`, `{,3}` as `{0,3}`, `\@` as `@`, a Regexp inside another). A Regexp
  with a flag, or with other syntax only Ruby has, gets no `pattern`: so does one with a quantifier on what
  matches no character (`\b+`, `(?=a)*`) or with `]` first in a class (`[^]a]`). `JSONSchema.pattern` returns
  nil for it.
- Fixed: `json_schema` showed the names inside a default as Ruby has them. A model instance now shows a field's
  own `key:`, and `cased(...).json_schema` shows field names and map keys in the casing, as a request sends them.
- Fixed: a class's own `self.validate`, `self.new` or other method it is validated with was used for the first
  call only, and then replaced by the generated one without a word. A subclass did not inherit it, and one from an
  extended module could be missed too. It is now used on every call, and `super` calls the model's.
- Fixed: `private_class_method :new` no longer ends when the class compiles.
- `Error#input` and `Error#to_h` read an error under a Hash in one step. They walked every pair of the
  Hash for each error, so 20,000 undeclared keys under `extra: :forbid`, or 20,000 bad values of a
  `Map`, took 45 seconds to render.
- A class that reaches itself through an `AnyOf` (`Field AnyOf[Integer, Expr]` in `Expr`) is bounded by
  `max_depth:`: a deeper value is a `union_type` error. Nothing bounded it before, and deep input raised
  `SystemStackError` out of `validate`. The README said such a class could not be declared; it can.
- The cache of converted map keys of a casing starts again when it is full. It used to stop taking
  keys, so one request with 4,096 made-up keys made every later `cased(...)` map 4.6 times slower (7.9
  times with YJIT) for the life of the process.
- A map key that is a String subclass is looked up in that cache as a plain copy: its own `eql?` ran
  inside `cased(...).validate`.
- Boolean text is looked up in one table of the 82 spellings of the twelve words, not compared with
  each word: two Boolean text fields validate 1.9 to 2.5 times faster, 2.9 to 4.6 times with YJIT. The
  same text is accepted and refused.
- `Any`: a Hash nested `max_depth: 256` deep is copied within a Fiber's stack (232 levels before).
- A `Map` in a Hash that compares by identity reports a key that is a `BasicObject` (it raised
  `NoMethodError`: `nil?`).
- The plain engine stores an `Adornment::Model::Error` given as an item of a `List[Any]` or a value of
  a `Map[..., Any]`, as the other engines do; it took it for the item's failure.
- The conformance suite covers all of the above on every engine, and spec/engines_together_spec.rb
  checks a class of each engine inside a class of each engine on every entry point.
- `engine: :rules` (experimental) is faster where a value is converted or refused, with the same results:
  - Each scalar rule (`IntegerRule`, `StringRule`, ...) has its whole `apply` in its own class: the type, what
    the mode converts, the constraints, what is stored. They shared one method with three hooks before. A
    rule that converts nothing has its type error ready. The method the engine generates is as it was.
  - Against the default engine, one process per case: invalid strict input 0.69 times its speed in the
    interpreter and 0.82 with YJIT (0.45 and 0.57 in 0.2.0), invalid lax input 0.74 and 0.84 (0.63 and
    0.85), text that is converted 0.80 and 0.93 (0.68 and 0.94), errors two classes down 0.73 and 0.74
    (0.64 and 0.69). Valid input is as fast as before: 0.93 to 1.05 times the default engine's speed.
  - `spec/golden/rules_sources.txt.gz` records what it generates (`rake golden` writes both files), and
    `benchmarks/check_rules.rb` is its speed gate against the default engine.
  - It stays experimental and codegen stays the default: input that is refused runs at 0.69 to 0.93 times
    codegen's speed, and at `max_depth: 256` in a Fiber it reads a list of maps of a class 158 levels deep
    where codegen reads 256 (docs/plan.md).
- The conformance suite reads a class in a map, in a list of maps and with validated items at the default
  `max_depth` in a Fiber, on every engine.
- The example that reads thousands of errors under one Hash compares two sizes; with a limit in seconds it
  failed on a busy machine.

## 0.2.0 (2026-12-23)

- `validate_attributes(object)` and `validate_attributes_to_h(object)` read an ORM row, a Struct, any
  object with readers, or a Hash with Symbol or String keys, nested objects and lists included.
  `cased(...).validate_attributes_to_wire(object)` writes the result in a casing. Until now the caller
  copied the object into a Hash with String keys first. With the default engine and `:rules` the object
  is read and checked in one pass. An engine may define its own methods (`install_attributes`); the
  others share one reader.
- `engine: :rules`, experimental: a second engine with the results of the default one. Its rules are
  ordinary Ruby classes, one per type, not generated code; the methods it generates only read the keys and
  recognize common valid values. Valid input takes about as long as with `:codegen`, which stays the default;
  invalid input, and text that has to be converted, take longer.
- The conformance suite checks that an engine matches a text against a `pattern:` once: matched twice, a
  hostile text could use up the Regexp's timeout twice.
- `to_wire` is generated for each class, as `to_h` is, instead of read from the schema on every
  call: about 4.5 to 9 times faster on the benchmark's models. `to_h`, `to_wire` and
  `cased(...).to_wire` now come from one serializer.
- ISO 8601 text for `Time` and `Date` fields is read about 2.5 to 5 times faster in its usual forms
  (`2026-10-25`, `2026-10-25T13:45:30.123Z`, with an offset or without). The values are the same.
- Compiling a class takes about 35% to 40% less time. It generates the methods for the class's own key
  style, and those for the other one (Symbol keys for most classes: `new(...)`) on their first call.
  `Adornment::Model.compile_all!` still generates both at boot.
- The `erb` dependency is gone: the code generator writes its source with one small class per type, not
  with ERB templates. The generated methods are the same, line for line.
- `attr_reader`, `attr`, `attr_writer` and `attr_accessor` are Ruby's own in a model class; only
  adornment-core attaches a `Field` to a method. After one `Field`, `attr_reader :a, :b` no longer
  raises: `a` is the field, `b` an ordinary reader. `attr_accessor :a` no longer raises either. An
  inherited field's reader defined again without a `Field` raises when the class compiles.
- The schema holds an `AnyOf`'s members as ordinary type nodes (version 9), not compiled adapters.
- A `TypeAdapter` no longer creates an anonymous class and wraps each value in a Hash: the engine makes
  a validator for the type alone. Creating one is about 3.5 to 6 times faster (11 to 23 times with
  YJIT), validating one number or String 1.7 to 4 times, and a class with `AnyOf` fields 1.5 to 3
  times. Results and errors are the same.
- `TypeAdapter#model` is not a class any more (it still answers `model_config`, which adornment-api
  0.1 reads), `ValidationError#dto` is nil when `TypeAdapter#validate!` raises, and
  `Adornment::Model.classes` lists no adapters. `validate:` inside a `TypeAdapter`'s type still raises,
  now saying why.
- `Adornment::Model.json_reader`: a gem may read the text of `validate_json` itself, and leave to this
  gem what it is not sure about. Nothing changes unless one is set.
- `engine: :native` is gone, and raises `ArgumentError` like any unknown engine. It needed a gem that was
  never released; adornment-model-native is now a reader for `json_reader`.
- An engine may define `value_validator(node, config, casing)`; without it, the plain engine validates
  `TypeAdapter`s and the members of an `AnyOf`.
- `validate:` inside an `AnyOf` member raises at the `Field` line and says it does not work there. It
  raised on first use before, asking for a method that would not have helped.
- Fixed: the class's `pattern_timeout:` applies to a `pattern:` inside an `AnyOf`, and the warning about
  a pattern without a timeout names the field.
- Fixed: `to_wire` and `cased(...).to_wire` raised `SystemStackError` for an `Any` value that
  contains itself. They keep the cycle as stored where it closes, as `to_h` does; `to_json` raises
  `JSON::NestingError`.
- Fixed: with json 2.13.0 to 2.15.1, `to_json` could fail for every object until the process restarted, with
  `JSON::NestingError`, after it had refused values JSON cannot hold (NaN, or a value that contains itself).
- Fixed: with a casing, a map key that is not valid text (broken UTF-8, or UTF-16) raised instead of
  giving a `string_unicode` error, so an adornment-api app with a `casing:` answered 500 to such a JSON
  body; it answers 422 now. Writing such a key in a casing (one a validator returned) leaves it as it
  is. A map key given as an unfrozen String of the caller's own is no longer frozen.
- Fixed: `cased(...).to_wire` leaves out an `Any` field given `Unset`, as `to_wire` does.
- Fixed: where a field, list or map declares a class and holds an instance of its subclass, `to_h`, `to_json`
  and `cased(...).to_wire` leave out a field that only the subclass declares with `default: Unset`. They
  wrote `Unset` for it. `to_h` takes about 10 ns longer per object for this check, and no longer with YJIT.
- Fixed: `cased` on a class that nests one it cannot case (`keys: :symbol`, or two fields with one
  key) raised the first time and returned an unusable object after that. It now raises every time,
  also when the class is inside an `AnyOf`.

## 0.1.0 (2026-12-22)

The first beta release: validating data transfer objects for Ruby, declared with
adornment-core annotations and compiled into specialized Ruby methods.

- **Declaring:** `include Adornment::Model[mode:, extra:, keys:, max_depth:, frozen:, engine:,
  pattern_timeout:]` (inherited by subclasses), then `Field(type, **constraints)` above an
  `attr_reader`, and `Validates(:field)` above custom validators.
- **Types:** Integer, Float, String, Symbol, Boolean, Time, Date, `Any`, nested model classes,
  `List[T]`, `Map[K, V]` with `Key[K]`, `Optional[T]`, `AnyOf[A, B]` and `default: Unset`.
- **Constraints:** `gt ge lt le`, `min_length max_length pattern`, `in:`, `min_items max_items`,
  on fields, list items and map keys and values.
- **Validating:** `validate` (a frozen instance or a `Failure`, never raises), `validate!`,
  `new(**fields)`, `validate_json` (duplicate keys are `invalid_json`), `validate_to_h`.
- **Errors:** `type`, `loc`, `msg`, `input` and `ctx` per error.
- **Serializing:** `to_h`, `to_json`, `JSONOutput.generate`.
- **Names outside Ruby:** a field's `key:`, and `Klass.cased(:camel | :snake | :pascal | :kebab)`
  for reading and writing every nested class in that casing (`to_wire`, `validate_to_wire`).
- **JSON Schema:** `Klass.json_schema(mode: :input | :output)` and `JSONSchema::Generator`.
- **TypeAdapter:** `TypeAdapter[type, **constraints]` validates one type on its own.
- **Engines:** `:codegen` (default; ERB templates compiled once per class) and `:plain` (an
  interpreter); both pass the conformance suite shipped in the gem
  (`require "adornment/model/rspec/engine_conformance"`).
- **Requirements:** Ruby >= 3.3, adornment-core ~> 0.1, json >= 2.13, erb >= 4.0.

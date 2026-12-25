# The IR

The IR is the contract between the model and its engines. `IR.build(klass)` produces it once per
class, when the class compiles; `Klass.schema` returns it. An engine's `install(klass, ir)` reads
the IR and nothing else: not the annotations, not the class's configuration, not `Field`. Its
`value_validator(node, config, casing, json: false)` gets one type node, for a value outside any class (a
`TypeAdapter`'s, or an `AnyOf` member's); with `json: true` its values come from JSON.parse.
An `AnyOf` member's `config` may have the mode `:strict_json`: `:strict`, and what JSON writes for a type (`Coerce::TABLES`).

Current version: **9** (`Adornment::Model::IR::VERSION`).

## Invariants

- Deep-frozen plain data: Hashes, Arrays, Sets, Symbols, Strings, Integers, Floats, `true`,
  `false`, `nil`, Regexps.
- The only objects with behavior: model classes (nested types), literal defaults (frozen values of the
  field's type), `default_factory` Procs, and the Regexps of `pattern:`.
- Values are final. Engines use them as they are and never re-normalize: a Regexp already has its
  timeout, an `in:` set is already a frozen Set of frozen members, and display text is already
  rendered (`shown:`).
- `spec/ir_spec.rb` holds these invariants and the shape of the fixture schemas.

## Shape

```ruby
{
  version: 9,
  name: "User",                       # Module#name, or nil for an anonymous class
  config: { mode: :lax, extra: :forbid, keys: :string, max_depth: 64, pattern_timeout: nil, frozen: true },
  recursive: false,
  fields: [
    { name: :id, required: true, location: "app/models/user.rb:4",
      type: { kind: :integer, nullable: false, constraints: { gt: 0 }, shown: { gt: "0" }, validators: [] } },
    { name: :role, required: false, default: "user",
      type: { kind: :string, nullable: false, constraints: { in: #<Set: {"admin", "user"}> },
              shown: { in: "'admin' or 'user'" }, validators: [] } },
    { name: :nick, required: false, default: nil,               # Field Optional[String], default: nil
      type: { kind: :string, nullable: true, constraints: {}, shown: {}, validators: [] } },
    { name: :rows, required: true,
      type: { kind: :list, nullable: false, constraints: { max_items: 100 }, shown: { max_items: "100" }, validators: [],
              item: { kind: :list, nullable: false, constraints: { max_items: 3 }, shown: { max_items: "3" }, validators: [:pair],
                      item: { kind: :integer, nullable: true, constraints: { gt: 0 }, shown: { gt: "0" }, validators: [] } } } },
    { name: :address, required: true,
      type: { kind: :dto, nullable: false, class: Address, constraints: {}, shown: {}, validators: [] } }
  ],
  features: [:defaults, :forbid, :item_validators, :lax, :lists, :nested, :nested_lists, :nullable, :nullable_items]
}
```

### Top level

| Key | Value |
|---|---|
| `version` | `IR::VERSION`. An engine that reads another shape refuses the IR. |
| `name` | `Module#name` of the class (Module's own method, so an overridden `name` is ignored), or nil. |
| `config` | `mode` (`:lax`/`:strict`), `extra` (`:ignore`/`:forbid`), `keys` (`:string`/`:symbol`), `max_depth` (1..256), `pattern_timeout` (seconds or nil), `frozen` (true/false; read only by the shared initializer, so engines need not handle it, and it is not a version change). Merged along the class's ancestors. The engine choice is not part of it: it says how to compile, not what the declaration means. |
| `description` | What the class is, for its JSON Schema (`Adornment::Model[description: ...]`), a frozen String. Present only when the class itself states one: a subclass does not inherit it, and it is not configuration. Engines need not read it, and it is not a version change. |
| `recursive` | Whether the class can reach itself through the types of its nested fields, at any level of their types (A → A, or A → B → A). Only recursive classes check `max_depth`. |
| `fields` | Declaration order. Inherited fields come first, in the root ancestor's order. A subclass's `Field` for an inherited name replaces that field in its place, and new names follow. |
| `features` | The features the class uses, sorted (see below). |

### A field

| Key | Value |
|---|---|
| `name` | Symbol matching `/\A[a-z_][a-zA-Z0-9_]*\z/`. It becomes an ivar, a Hash key and part of generated source. |
| `key` | The field's name outside Ruby (`"office-name"`), a frozen String: what String-keyed input, error paths, JSON Schema and `to_wire` use. Present only when it differs from `name` (`IR.key(field)` answers either way). |
| `type` | The field's type node (below): the root of its type tree, holding the field's own constraints. |
| `required` | A missing key is a `missing` error: the field has no default. Whether nil is allowed is the type's (`nullable`). |
| `default` | A literal default (deep-frozen, checked against the type tree; nil only when the root node is nullable). Present only when declared: `default: nil` is the key with the value nil. `Unset` marks a field that stays unset when its key is missing. |
| `default_factory` | A zero-argument Proc, called for a missing key. Its result is deep-frozen and not checked. Present only when declared. |
| `location` | `"path:line"` of the `Field(...)` call, when known. An inheriting class has the very same String object. |
| `validators` | The class's `Validates` methods for the field, in the order they run. Present only when there are any. |
| `title`, `description`, `examples`, `deprecated` | What the field says about itself, for its JSON Schema: two Strings, an Array of plain JSON data (String keys), `true` or `false`. Each present only when declared. Engines need not read them, and they are not a version change. They are the field's and never a type node's: a node says what a value must be. |

### A type node

Every type, at every level, is one node:

| Key | Value |
|---|---|
| `kind` | `:integer`, `:float`, `:string`, `:symbol`, `:boolean`, `:time`, `:date`, `:any`, `:any_of`, `:dto`, `:list`, `:map`. `:time` and `:date` nodes have `format:`, the frozen list of formats their text may have (`:iso8601`, `:httpdate`, `:rfc2822`, `:unix`, strptime Strings). |
| `nullable` | `true` for `Optional[...]`: nil is a valid value here, and skips the node's constraints, validators and (for a list) items. `Optional` has no node of its own. Always `true` for `:any`, whose nil is a value like any other: item validators see it. |
| `constraints` | Option => final value (below). For a list: its own `min_items:` / `max_items:`; for a map, `min_entries:` / `max_entries:`. |
| `shown` | Option => the constraint as messages print it. |
| `validators` | The `validate:` methods of this position in `List[...]`, `Map[...]` or `Key[...]`, run on each item, value or key at this level, in order. A field's root node has none. |
| `class` | `:dto` only: the nested Model class. |
| `item` | `:list` only: the item's node (a list node for a list of lists). |
| `key` | `:map` only: the key's node (`:string`, `:symbol` or `:integer`, never nullable), with `Key[...]`'s constraints and validators. |
| `value` | `:map` only: the value's node. |
| `members` | `:any_of` only: the node of each member type, in order. The first that accepts the value in strict mode reads it, else the first that reads what JSON writes for it. Engines do not walk them: `AnyOf::Reader` builds a validator per member, which `Coerce.for(node, ...)` returns. |

`Field List[List[Optional[Integer], gt: 0], max_items: 3, validate: :pair], max_items: 100` is
the `rows` field above: `Field`'s keywords go to the root (the outer list), the outer `List[...]`'s to its
item (the inner list), the inner one's to the integers.

### Kinds and their constraints

`Constraints::KINDS` is the source; checks run in `Constraints::OPTIONS` order, and the first
failing check is the value's error.

| Kind | Ruby type | Constraints | After the type check |
|---|---|---|---|
| `:integer` | Integer | `gt ge lt le in` | |
| `:float` | Float | `gt ge lt le in` | finite (`not_finite`) |
| `:string` | String (exact class) | `min_length max_length pattern in` | valid text (`invalid_encoding`) |
| `:symbol` | Symbol | `in` | |
| `:boolean` | `true` / `false` | | |
| `:any` | anything, nil included | | none: the value is stored as a deeply frozen copy (`Frozen.copy`), `depth_exceeded` past `max_depth` |
| `:any_of` | whatever its first accepting member stores | `in` | |
| `:dto` | a model class | | |
| `:list` | Array | `min_items max_items` | |
| `:map` | Hash | `min_entries max_entries` | every key, then its value |

### Constraint values (`constraints:`) and display text (`shown:`)

| Option | Stored value | `shown:` |
|---|---|---|
| `gt` `ge` `lt` `le` | the number as declared | `inspect` |
| `min_length` `max_length` `min_items` `max_items` | the Integer | `inspect` |
| `pattern` | a frozen Regexp. A Regexp that can backtrack (not `Regexp.linear_time?`) and has no timeout of its own gets the class's `pattern_timeout:` (a copy). A Regexp that is not frozen is a frozen copy that keeps its timeout. | `inspect` |
| `in` | a frozen Set of the members (Strings frozen) | the declared members, `inspect`ed, joined by `", "`. Members are unique: `Field` rejects one listed twice, so the Set and the text never disagree. |

`shown:` is the only source of display text: engines put it into `Messages` templates and never
format a constraint themselves.

### Features

What an engine must support for the class. An `AnyOf`'s members add none of their own. Each engine declares `SUPPORTS`, and a class using
any other feature does not compile with it (`NotImplementedError`).

| Feature | Used when |
|---|---|
| `:symbol` | a node at any level has type Symbol |
| `:any` | a node at any level is `Any` |
| `:any_of` | a node at any level is an `AnyOf` |
| `:renamed` | a field has a `key` |
| `:unset` | a field has `default: Unset` |
| `:nullable` | a field's root node is nullable (`Field Optional[...]`) |
| `:nullable_items` | a node below a field's root is nullable (`List[Optional[...]]`) |
| `:defaults` | a field has a literal default other than nil (`default: nil` needs only `:nullable`) |
| `:default_factory` | a field has a Proc default |
| `:nested` | a node at any level is a model class |
| `:lists` | a field is a list |
| `:nested_lists` | a list's item is a list, at any level |
| `:item_validators` | a node at any level other than a map key has `validators:` (`validate:` in `List[...]` or `Map[...]`) |
| `:maps` | a node at any level is a map |
| `:map_key_constraints` | a map's key has constraints or validators (`Key[...]`) |
| `:pattern` | a node at any level has `pattern:` |
| `:custom_validators` | a field has validators |
| `:recursive` | `recursive: true` |
| `:lax` | `mode: :lax` |
| `:forbid` | `extra: :forbid` |

Every engine handles the rest: Integer, Float, String and Boolean values, the number, length and
`in:` constraints, both key styles, `validate_json` and `to_h`.

## When it changes: the JSON reader and writer

adornment-model-native is no engine: it reads the text of `validate_json` in Rust, writes outputs as text, and gives
up on anything it is not sure about (`lib/adornment/model/json_reader.rb`, `Model.json_writer`). Its `Native::Plan` and
`Native::OutputPlan` read the IR's node kinds. A scalar kind or a
constraint it does not know goes to this gem's own validator; anything new on a list, a map, a field or a class has
to be added there, or refused. It also uses `Engine.value_validator`, `IR.key`, `Casing.key`, `Temporal::KINDS`,
`Temporal.iso` and `Attributes.list`, and builds a `Failure`: renaming one of them changes it too.

## Versions

| Version | Change |
|---|---|
| 1 | `version:` and `features:` added. Constraints held the declared values. |
| 2 | `constraints:` hold final values (`pattern:` with `pattern_timeout:` applied, `in:` a frozen Set). `shown:` added, on fields and list items. The unbounded-pattern warning moved from the code generator to the IR builder. |
| 3 | Type nodes are recursive: `{ kind:, constraints:, shown:, validators:, class:/item: }` at every level, a field's own constraints in its root node (no field-level `constraints:`/`shown:`); lists of lists; item validators (`validators:` on a node). Features `:nested_lists`, `:item_validators`. |
| 4 | `nullable:` on every node (`Optional[T]`); the field-level `optional:` is gone (`required:` means "has no default"). Feature `:optional` replaced by `:nullable` and `:nullable_items`; `default: nil` no longer counts as `:defaults`. |
| 5 | Kind `:any` (`Any`: no type check, no constraints, `nullable: true`) and feature `:any`. |
| 6 | Kind `:map` with `key:` and `value:` nodes; constraints `min_entries` / `max_entries`; features `:maps`, `:map_key_constraints`. |
| 7 | Kinds `:time` and `:date` with `format:`; their bounds (`gt ge lt le`) are frozen Time and Date values; feature `:temporal`. |
| 8 | A field's `key:`, the default `Unset`, and kind `:any_of` with `members:`; features `:renamed`, `:unset`, `:any_of`. |
| 9 | The `members:` of an `:any_of` node are type nodes. Up to version 8 each was a strict `TypeAdapter` holding a compiled class; until adornment-api reads the nodes, a member also answers `node` with itself. |

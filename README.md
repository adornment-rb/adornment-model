# adornment-model

Validating data transfer objects for Ruby, declared with
[adornment-core](https://rubygems.org/gems/adornment-core) annotations and compiled into specialized Ruby methods.
Depends on adornment-core and json. Ruby >= 3.3.

The design is in [docs/codegen-proposal.md](docs/codegen-proposal.md); speed in
[BENCHMARKS.md](BENCHMARKS.md).

Version 0.2.3, a beta ([CHANGELOG.md](CHANGELOG.md)): scalar fields, times and dates, nested DTOs, lists,
maps, `Optional`, `AnyOf`, `Any` and defaults, inheritance, custom validators, key casing,
`validate_json`, `validate_attributes`, `to_h`, `to_json`, JSON Schema and `TypeAdapter`.

```ruby
require "adornment/model"

class User
  include Adornment::Model[mode: :lax, extra: :forbid]

  Field(Integer, gt: 0)
  attr_reader :id

  Field(String, min_length: 1, max_length: 50)
  attr_reader :name

  Field(String, in: %w[admin user])
  attr_reader :role

  Field(Boolean, default: true)
  attr_reader :active

  Field(Optional[String], default: nil)
  attr_reader :nick
end

User.validate("id" => "7", "name" => "Ada", "role" => "user", "active" => "yes")
# => #<User id=7, name="Ada", role="user", active=true, nick=nil>

failure = User.validate("id" => 0, "name" => "", "role" => "root", "x" => 1)
failure.errors.map(&:to_s)
# => ["id: Input should be greater than 0", "name: String should have at least 1 character",
#     "role: Input should be 'admin' or 'user'", "x: Extra inputs are not permitted"]
failure.errors.first.to_h # the error record (see Errors, below)
# => {type: :greater_than, loc: [:id], msg: "Input should be greater than 0", input: 0, ctx: {gt: 0}}

User.validate!(input)                                    # raises Adornment::Model::ValidationError
User.validate_json('{"id":7,"name":"Ada","role":"user"}') # parses, then validates (below)
User.new(id: 1, name: "Ada", role: "admin")              # keywords, validated
User.schema                                              # frozen plain data
User.__model_source                                        # the generated code
```

## Declaring

- `include Adornment::Model[mode:, extra:, keys:, max_depth:, pattern_timeout:, frozen:, description:]`: `mode: :lax` (default) coerces text and
  numbers with the rules in `Coerce::LAX` (Boolean: the Integers 1 and 0,
  and `true`/`false`, `1`/`0`, `yes`/`no`, `on`/`off`, `t`/`f`, `y`/`n` in any case); `:strict`
  takes exact types only, and from `validate_json` also what JSON has no other way to write: text for a
  `Symbol`, a `Time` or a `Date`, and a whole number for a `Float`. `extra: :ignore`
  (default) drops undeclared keys; `:forbid` reports them. `keys: :string` (default) or `:symbol`
  is the key style `validate` reads.
- `Field(type, **constraints)` above exactly one `attr_reader`. Types: `Integer`, `Float` (finite),
  `String`, `Symbol`, `Boolean`, `Time`, `Date` (Ruby's own classes; see [Times and dates](#times-and-dates)), Model classes (nested: errors come back with full paths,
  `[:address, :zip]`; each class keeps its own `mode:` and `extra:`), `List[...]` and
  `Map[...]` of any of them, `Optional[...]` of any of these, which allows nil, and `Any`, every
  value (all below). Constraints: `gt: ge: lt: le:` (numbers; for Time and Date, values of their kind), `min_length: max_length: pattern:`
  (strings), `in:` (Integer, Float, String, Symbol), `min_items: max_items:` (lists),
  `min_entries: max_entries:` (maps).
  **Keyword arguments constrain the type immediately to their left.**
- `title: description: examples: deprecated:` on a `Field`, and `description:` in `Adornment::Model[...]`, are for
  the [JSON Schema](#descriptions) and change nothing about validation.
- `max_depth:` (default 64, at most 256): for classes that nest themselves (directly, through
  others, through a list or through an `AnyOf`), how deep one input may go; deeper input is a
  `depth_exceeded` error. The default fits a Fiber's stack on every engine. Above about 100, two things
  need more stack than a Fiber has by default, so on a Fiber-based server keep `max_depth:` lower, or set:
  - `RUBY_FIBER_VM_STACK_SIZE` for maps of the class on `:rules` (with 524288, a list of maps 256 deep validates);
  - `RUBY_FIBER_MACHINE_STACK_SIZE` for `==`, `hash` and `inspect` of an instance nested that deep (2097152 is
    enough for 256). Without it they raise a `SystemStackError`; Ruby 3.4 with YJIT on Linux crashed.
- `pattern:` and untrusted input (ReDoS): a match is bounded by the Regexp's own `timeout:`
  (`Regexp.new(source, timeout: 0.1)`), else by `pattern_timeout: 0.1` (seconds, default nil,
  inherited), else by the global `Regexp.timeout`. A match past it is the value's
  `pattern_timeout` error, never a raise. `pattern_timeout:` applies only to patterns that can
  backtrack (`Regexp.linear_time?` is false) and have no timeout of their own; linear ones are
  used as declared. A pattern that can backtrack with no limit at all warns once when its class
  compiles, at its `Field(...)` line. `Regexp.timeout` counts only if it is set by then: set it
  at boot, before DTO classes compile (their first use).
- `default: value` (deep-frozen once, shared; it must pass the field's type and constraints;
  `nil` only for an `Optional[...]` or `Any` type) or `default: -> { ... }` (called for each missing key;
  its result is deep-frozen, not checked): what a missing key gives, which makes the field
  omittable. A default never replaces an explicit `nil`. Prefer literal defaults (free); a
  factory's mutable result is copied (one object), never frozen in place, so return frozen
  values from factories when you can.
- `validate` never raises and never returns a wrong result, whatever the input values: odd
  Hashes are read through a plain copy, text must be ASCII or valid UTF-8 (`string_unicode`),
  Floats must be finite (`finite_number`), types are tested with `Module#===`
  (docs/codegen-proposal.md, "Robustness").
- Inheritance: `class Admin < User` has `User`'s fields, in their order, then its own. A
  `Field(...)` + `attr_reader` for an inherited name replaces that field entirely (type,
  constraints, default; nothing is merged) and keeps its place. An `attr_reader`
  for an inherited name without a `Field` above it raises, and so does a `def`, `undef` or
  `private` of an inherited field's reader (at compilation); a field cannot be removed. The configuration is
  inherited; `include Adornment::Model[...]` in the child merges its keys over the parent's.
  Each class compiles its own methods (`User.validate` never runs `Admin`'s code, nor the
  reverse). Compiling a class compiles its ancestors, so after that a `Field` added to an
  ancestor raises. Where `User` is declared, an `Admin` instance passes as it is.
- Custom validators: `Validates(:field, ...)` above `def self.x(value)`. One runs only for a
  value from the input that passed every built-in check, and for a `nil` given to an
  `Optional[...]` or `Any` field (never for a default or a missing key). It gets the validated value
  (Strings frozen) and returns the value to keep (transformed or not; deep-frozen, not checked
  again) or `Adornment::Model.error("message", code: :custom)`. A validator that raises gives a
  `validator_error` (the message names the method and the exception class, never the
  exception's message); signals and `exit` propagate. Several run in order, and the first error
  stops them. Subclasses inherit them by field name and replace one by redefining its method.

  ```ruby
  Validates(:name)
  def self.normalize_name(value) = value.strip.empty? ? Adornment::Model.error("must not be blank") : value.strip
  ```
- DTO classes reserve constants starting with `MODEL_` (the generated code's table and helpers).
- Mistakes raise when the class is defined: unknown types or constraints, a `def` or a writer after
  a `Field`, a field name that would replace a method every DTO needs, a validator that does not
  take one argument. A `Field` with no reader after it, an inherited field's reader defined again
  without a `Field`, and a `Validates` of a field the class does not have, are reported at the first
  use.
- A `Field` belongs to the first method defined after it: in `attr_reader :a, :b`, only `a` is a
  field, and `b` is an ordinary reader that is always nil. Write one `attr_reader` per `Field`.

### Where validation goes

| Written as | Validates | Runs |
|---|---|---|
| `Validates(:tags)` above `def self.x(value)` | the whole field value (the list, once) | after every built-in check of the field and of all its items passed |
| `validate: :x` inside `List[...]` | each item at that level | per item, after that item's own checks passed (never a nil item) |

They are different scopes, not alternatives: one sees the list, the other each item.

```ruby
Field List[List[Integer, gt: 0, validate: :even], validate: :pair], max_items: 10
attr_reader :rows

def self.even(n) = n.even? ? n : Adornment::Model.error("must be even")       # each number
def self.pair(row) = row.size == 2 ? row : Adornment::Model.error("needs two") # each row

Validates(:rows)
def self.not_all_zero(rows) = rows.flatten.any?(&:positive?) ? rows : Adornment::Model.error("is empty")
```

### A `validate` of your own

A class can define `validate`, `new` or any other method it is validated with (`validate!`, `validate_json`,
`validate_json!`, `validate_to_h`, `validate_attributes`, `validate_attributes_to_h`), and call the model's with
`super`:

```ruby
class Contact
  include Adornment::Model[]

  Field String
  attr_reader :email

  # Older clients send "mail".
  def self.validate(input)
    input = input.merge("email" => input["mail"]) if input.is_a?(Hash) && input.key?("mail")
    super
  end
end

Contact.validate("mail" => "ada@example.com").email # => "ada@example.com"
```

It runs on every call, for subclasses too, and may also come from a module the class extends. `validate!` calls
`validate`, and `validate_json!` calls `validate_json`. Nothing else goes through it: not the other methods, not
another casing (`cased(:camel)`), and not another model with a field of this class. A check that must always run belongs in a validator.

## Lists

`List[item, **item_constraints]`, `List` being `Adornment::Model::List` (visible in a class
body; in a block, or where your namespace has its own `List`, write the full name). Keyword
arguments constrain the type immediately to their left: those inside `List[...]` each item,
`min_items:` / `max_items:` the list (given to whatever holds it: the `Field`, or an enclosing
`List[...]`). Sizes are checked before any item; every item is checked, and an item's error
carries every index: `[:tags, 3]`, `[:rows, 2, 0]`, `[:items, 0, :sku]`.

```ruby
Field List[String, min_length: 1, pattern: /\A[a-z]+\z/], min_items: 1, max_items: 10
Field List[Address, validate: :deliverable]                     # an item validator
Field List[List[Integer, gt: 0], max_items: 3], max_items: 100  # a list of lists
```

| adornment-model | Java (Bean Validation) |
|---|---|
| `List[String, min_length: 1]` | `List<@Size(min = 1) String>` |
| `Field List[String], max_items: 10` | `@Size(max = 10) List<String>` |
| `List[List[Integer, gt: 0], max_items: 3]` | `List<@Size(max = 3) List<@Positive Integer>>` |
| `List[Address, validate: :deliverable]` | `List<@Deliverable Address>` |

A frozen list whose items need no change is kept as it is; otherwise the result is a new frozen
Array (coerced items, frozen string copies, items an item validator transformed). A literal
default is checked at every level (size and each item). Mistakes raise at the `Field` line with
its location: a constraint on the wrong level names the right one
(`min_length: applies to the items, not the list; did you mean List[String, min_length: 1]?`),
an unknown keyword gets a did-you-mean, `List[]` and `List[A, B]` raise. A model class called
`List` (or `Optional`) in your namespace shadows `Adornment::Model::List` (or `Optional`); its
`[...]` raises, saying so.

## Maps

`Map[K, V, **value_constraints]` (`Adornment::Model::Map`): a Hash from keys of type K to values
of type V, Java's `Map<K, V>`, without a model class. The keyword
rule is the List one: keywords constrain the type immediately to their left, so those inside
`Map[...]` constrain each value (and `validate:` runs on each value), and `min_entries:` /
`max_entries:` go where the map is used (the `Field`, or an enclosing `List[...]` or
`Map[...]`). Key constraints go in `Key[T, **key_constraints]` (`Adornment::Model::Key`), only
as Map's first argument; `validate:` there runs on each key.

```ruby
Field Map[String, Integer, gt: 0], max_entries: 5
attr_reader :scores                                   # values > 0, at most 5 entries

Field Map[String, Address, validate: :deliverable]    # model values, a validator per value
attr_reader :by_city

Field Optional[Map[Key[String, pattern: /A[a-z_]+z/], Optional[List[String]]]], default: nil
attr_reader :tags_by_group                            # constrained keys, nullable list values

Field Map[String, Any]
attr_reader :attributes                               # free-form values
```

- **Keys** are String, Symbol or Integer, never nil. Lax mode converts keys as it converts
  values (`Map[Integer, V]` takes `"1"` as `1`, `Map[String, V]` takes `:a` as `"a"`); strict
  mode takes only keys of K. On the `validate_json` path every key is converted to K in both
  modes: JSON object keys are Strings (Symbols with `keys: :symbol`), whatever K is. Two keys
  that become the same key are a `duplicate_key` error at the second. Keys of other types
  (an Array, any object, nil) are the key type's error (`string_type`, ...), decided without calling them. Symbol keys
  from untrusted input create Symbols: bound the map with `max_entries:`.
- **Every key and every value is checked**, in input order, a key's checks before its value's.
  A value's validators run only when its entry has no error, and never get nil (an `Any`
  value's nil aside); `Validates(:field)` gets the whole map once every entry is clean.
- **Errors** name the key as given: `scores.math: Input should be greater than 0` (path
  `[:scores, "math"]`); a key's own error has the `[key]` marker after it:
  `tags.Bad Key.[key]: String should match pattern '…'` (path `[:tags, "Bad Key", :"[key]"]`,
  its `input` the key); the map's own, `scores: Dictionary should have at most 5 items after
  validation` or `Input should be a valid dictionary`.
- **The result** is a new frozen plain Hash in input order (String keys frozen), unless the
  input is a frozen plain Hash and nothing changed. A Hash subclass, a default, a default proc
  or identity comparison is read with Hash's own methods: none of the input's own methods, its
  default proc or its keys' `hash` runs. `to_h` gives a new Hash, model values dumped by their
  declared class, Any values by the Any rule.
- **Defaults:** a literal default Hash is checked at every level (size, each key, each value);
  a factory's result is frozen by the same rule as everything else.

| adornment-model | Java |
|---|---|
| `Map[String, Integer]` | `Map<String, Integer>` |
| `Map[String, Integer, gt: 0]` | `Map<String, @Positive Integer>` |
| `Field Map[String, Integer], max_entries: 5` | `@Size(max = 5) Map<String, Integer>` |
| `Map[Key[String, pattern: /…/], V]` | `Map<@Pattern(…) String, V>` |

Mistakes raise at the `Field` line: `Map[]`, `Map[String]`, three types, `Key[...]` outside
Map's key position, key types other than String / Symbol / Integer, `Key[Optional[...]]`,
value constraints that do not apply to V, map constraints inside `Map[...]` (they belong where
the map is used), `Hash[String, Integer]` (Ruby's `Hash.[]` builds a Hash: write `Map[...]`),
and a constant `Map` or `Key` in your namespace that shadows `Adornment::Model::Map` / `Key`.

## Nil: Optional[T]

Whether a value may be `nil` belongs to its type: `Optional[T]` (`Adornment::Model::Optional`,
visible where `List` is). Whether a key may be left out belongs to the field: `default:`. The
two are independent:

| Declared as | Key missing | `nil` given |
|---|---|---|
| `Field T` | `missing` error | `type` error |
| `Field Optional[T]` | `missing` error | `nil` |
| `Field Optional[T], default: nil` | `nil` | `nil` |
| `Field T, default: x` | `x` | `type` error |
| `Field Optional[T], default: x` | `x` | `nil` |

The same holds for nested classes and lists. `Optional[...]` takes no keywords: they constrain
`T` and apply only to values that are not nil (`Field Optional[String], min_length: 1` passes
`nil`, fails `""`). Inside a list, `List[Optional[String], min_length: 1]` allows nil items; a
nil item skips the item constraints and the item validators, and keeps its index.
`Validates(:field)` gets a given `nil` (it may reject it), never a default. Lax mode never
turns anything into nil (`""` is not nil); JSON `null` is nil. Under `extra: :forbid` a key
given as `nil` is a present key.

```ruby
Field Optional[List[Optional[String], min_length: 1]], max_items: 10, default: nil
attr_reader :tags # nil, [], or up to 10 items, each nil or a non-empty String
```

| Declared as | Means |
|---|---|
| `Field Optional[String]` | required, may be nil |
| `Field Optional[String], default: nil` | may be left out (nil) or nil |
| `Field String, default: "x"` | may be left out ("x"), never nil |
| `List[Optional[String]]` | a list whose items may be nil |

`Optional[T]` without a default is required: a missing key is an error. Write `default: nil` to
allow leaving it out.

Mistakes raise at the `Field` line: `Optional[]`, `Optional[A, B]`, keywords inside
`Optional[...]`, `Optional[Optional[T]]`, `default: nil` (or a nil in a literal list default)
where the type is not nullable, nil in `in:`, and the removed `optional:`.

**From `optional: true`** (removed, no alias): `Field(T, optional: true)` becomes
`Field(Optional[T], default: nil)`, the same behavior; with a default,
`Field(T, optional: true, default: x)` becomes `Field(Optional[T], default: x)`. One change:
the field's validators now get a given `nil`. For nil items write `List[Optional[T]]`
(`List[T, optional: true]` raises, saying so).

### Left out, or null: `Unset`

`default: Unset` leaves a field the input did not have as `Unset`, so it can be told apart from one
given as `nil`. An `Unset` field is left out of `to_h`, `to_wire` and `to_json`.

```ruby
Field Optional[String], default: Unset
attr_reader :break_start # Unset, nil or a String
```

## AnyOf

`AnyOf[String, Integer]` takes a value of one of several types. They are tried in order and strictly,
whatever the class's `mode:`, so `"5"` stays a String and `5` an Integer. A value that is none of the types is
then read as JSON writes them: `AnyOf[Integer, Date]` takes `"2026-10-25"` as a Date, `AnyOf[Integer, Symbol]`
`"open"` as a Symbol and `AnyOf[Float, String]` `1` as `1.0`, also inside a `List` or a `Map`. With a String among
the types text stays text: `AnyOf[Date, String]` never reads a Date. A `mode: :strict` class reads them from
`validate_json` only. A member may be a model class
(`AnyOf[String, FilterOperators]`), which validates with its own `mode:`; it, or a list or map of it, is tried
once, in its place in the order. `in:` is the only constraint.
A class may reach itself through an `AnyOf` (`Field AnyOf[Integer, Expr]` in `Expr`, or a list of it):
`max_depth:` bounds it, and a value nested deeper is a `union_type` error at the outermost `AnyOf`, as
any value is that none of the types accepts.

## Names outside Ruby

A field's `key:` is its name wherever the data is not Ruby's: String-keyed input, error paths, JSON
Schema, `to_wire` and `to_json`. Readers, `new`, Symbol-keyed input and `to_h` keep the Ruby name.
It is for a name Ruby cannot spell or a contract fixes; a whole naming convention is a casing
(below), chosen where the data is read or written.

```ruby
class OfficeFilters
  include Adornment::Model[]

  Field String, default: Unset
  attr_reader :office_name

  Field String, key: "services.id", default: Unset
  attr_reader :services_id
end

filters = OfficeFilters.validate!("office_name" => "Riyadh", "services.id" => "4")
filters.to_h    # => {office_name: "Riyadh", services_id: "4"}
filters.to_wire # => {"office_name" => "Riyadh", "services.id" => "4"}
```

Two fields written under one name raise when the class compiles.

### Key casing: `cased`

A class keeps its Ruby names; the casing of the data outside Ruby is the caller's choice, not the
class's. `User.cased(casing)` is the class read and written in `:snake`, `:camel`, `:pascal` or
`:kebab` (`:declared` is the class itself, unchanged). The engine compiles each casing the first
time it is asked for, as fast as the declared names.

```ruby
camel = User.cased(:camel)
user = camel.validate!("fullName" => "Ann", "homeAddress" => { "lineOne" => "1 Main St" })
user.full_name                  # => "Ann" (an ordinary User)
camel.to_wire(user)             # => {"fullName" => "Ann", "homeAddress" => {"lineOne" => "1 Main St"}}
camel.validate_to_wire(params)  # declared names in, camelCase out, in one pass
camel.json_schema               # properties "fullName", "homeAddress"; nested classes too
```

Every nested class follows the casing, and so do String map keys: read into snake_case before
their checks (two keys that are one there fail as `duplicate_key`) and written back in the casing
(two that would be one raise `Casing::KeyConflict`). Errors name the keys as sent
(`[:homeAddress, :lineOne]`) and read their input there. A field's own `key:` is kept in every
casing, the declared name of a renamed field is an undeclared key, and `Any` data is written as
it is. `TypeAdapter[type, casing:]` (or `adapter.with_casing(casing)`) does the same for the
classes inside a type. A class read with Symbol keys (`keys: :symbol`) has no casings, and an
engine that compiles none raises `Engine::Unsupported`.

## Any

`Any` (`Adornment::Model::Any`) accepts every value, nil included:
no type check, no coercion in either mode (`"42"` stays `"42"`), no constraints. It goes
wherever a type goes: `Field Any`, `List[Any]`. The presence rules do not change: `Field Any`
is a required key, `Field Any, default: nil` an omittable one.

```ruby
Field Any, default: nil
attr_reader :metadata          # nil, 42, "x", [1, {"a" => true}], ...
Field List[Any], max_items: 10 # constraints of the enclosing list still apply
attr_reader :items
```

**Immutability.** The value is stored as a deeply frozen copy, and the caller's objects are
never frozen or changed. One rule (`Adornment::Model::Frozen`), also for default factories' results and custom
validators' results:
- a mutable String, Array, Hash or Set, subclasses included, becomes its plain base class,
  frozen, its contents copied the same way; a Hash loses its `default` and `default_proc` and
  keeps identity comparison, and its keys are kept as they are;
- a value that is already deeply frozen (`Ractor.shareable?`) is kept, the very object (its
  levels are counted first, which takes about half as long as a copy);
- an exact Time or Date that is not frozen becomes a frozen copy (`Time#localtime` would change
  it in place);
- any other object (a Proc, an IO, a Struct, a model instance) is kept by reference, not
  frozen: freezing it would change the caller's object. Values from `validate_json` are plain
  data, so they are always deeply frozen;
- no method of the value is called (a subclass's own `dup`, `each` or `hash` never runs), and
  a value of Arrays, Hashes and Sets nested deeper than the class's `max_depth` (64) is a
  `depth_exceeded` error, never a stack overflow. A Set whose elements cannot be hashed again is kept as given.

Nothing is checked inside: invalid UTF-8, NaN and Infinity pass as they are.

**Validators.** `Validates(:field)` gets the copy, a given nil included, never a default.
`List[Any, validate: :x]` gets every item, nil included: Any has no non-nil part to check
first.

**`to_h`** dumps the model instances found inside an Any value by their own class, through
Arrays and Hash values at any depth; everything else is
returned as stored (a container with no instance inside is the stored object).

| Declared as | Means |
|---|---|
| `Field Any` | required, any value |
| `Field Any, default: nil` | may be left out (nil) |
| `List[Any]` | a list of any values |

Mistakes raise at the `Field` line: `Optional[Any]` (Any takes nil already), a constraint on
Any (`Field Any, min_length: 1`: "Any has no constraints"), and a constant `Any` in your
namespace that shadows `Adornment::Model::Any`.

## Times and dates

`Field Time` and `Field Date` take Ruby's own `::Time` and `::Date`, as `Field Integer` takes
Integers. A value is exactly one (no subclass, no `DateTime`, no ActiveSupport `TimeWithZone`,
whatever `Time.===` says) and is stored frozen: a frozen one is kept, the very object; one that is
not frozen is copied once.

```ruby
class Booking
  include Adornment::Model[]

  Field Time, ge: Time.utc(2020)
  attr_reader :starts_at                       # "2026-10-25T10:00:00+09:00", or a Time

  Field Date, format: ["%d/%m/%Y", :iso8601]
  attr_reader :day                             # "25/10/2026" or "2026-10-25", or a Date

  Field Optional[Time], format: :httpdate, default: nil
  attr_reader :since                           # "Sun, 25 Oct 2026 10:00:00 GMT"
end
```

**Text** becomes a value in lax mode, and on the `validate_json` path in strict mode too (JSON has
no other way to hold them); strict `validate` takes only Time and Date
values. `format:` (one format or a list, tried in order) says what text a field reads:

| `format:` | Reads | With |
|---|---|---|
| `:iso8601` (default) | `2026-10-25`, `2026-10-25T10:00:00Z`, `2026-10-25T10:00:00.5+09:00` | `Date._iso8601` |
| `:httpdate` (Time) | `Sun, 25 Oct 2026 10:00:00 GMT` | `Date._httpdate` |
| `:rfc2822` (Time) | `Sun, 25 Oct 2026 10:00:00 +0900` | `Date._rfc2822` |
| `:unix` (Time) | seconds since the epoch, as text or a number | `Time.at` |
| a strptime String | `"%d/%m/%Y"`, `"%Y%m%d"`, `"%d.%m.%Y %H:%M"`, `"%Q"` (milliseconds) | `Date._strptime` |

- Ruby's own field parsers read the text; the value is built only when the text matched completely
  and names a real day and clock time. `2026-02-30`, `24:00`, `23:59:60`, an offset past 23:59,
  text or whitespace around it and a two-digit ISO year are errors, never rolled over or guessed (`Time.iso8601`
  would answer March 2, the next day, the server's zone). Text with no offset is UTC.
- A Date reads a date-time only at midnight (`2026-10-25T00:00:00Z`); anything else is
  `date_parsing`.
- A strptime pattern is checked where it is declared: it must read back the year, month and day
  of a sample value, and for a Time the hour (with `%p` for a 12-hour clock). Month names (`%b`)
  are English only, as in Ruby.
- Numbers are read only with `:unix`; nothing guesses milliseconds (`"%Q"` reads them).
- Bounds are values of the field's kind: `Field Date, ge: Date.new(2020)`. `in:` does not apply.
- Errors: `datetime_type` / `date_type` for a value that is not text, `datetime_parsing` /
  `date_parsing` for text no format reads, with `ctx: {format: "%d/%m/%Y or ISO 8601"}`.

**Output.** `to_h` keeps the Time and Date values. `to_json`
writes them as ISO 8601: `2026-10-25T10:00:00Z` for UTC, the offset otherwise, microseconds only
when there is a fraction, `2026-10-25` for a Date, whatever format the field reads. It writes
through `Adornment::Model::JSONOutput.generate`, which is `JSON.generate` for every other value
(a `JSON::Coder`; no core class is patched). adornment-api renders responses with it.

## JSON

`validate_json(source)` (and `validate_json!`) returns what `validate(JSON.parse(source))` would,
for a class's `keys:` style (a `mode: :strict` class takes a little more from JSON: see [Declaring](#declaring)),
but never raises: a source that is not a String is a `json_type`
error, one that is not JSON a `json_invalid` error (`ctx: {error:}` holds the parser's message),
both at the input's path with the source as their `input`. It runs a generated variant that trusts JSON.parse's
plain output, and skips the per-object entry guard and the subclass checks. It keeps the text
check: JSON.parse passes broken UTF-8 through. Documents deeper than JSON.parse's `max_nesting`
(100) are `json_invalid`, and so is a document with a duplicate key, on every supported json
(the gem requires json 2.13 or later, the oldest that can reject them: on json 2.x the parse
passes `allow_duplicate_key: false`, json 3 rejects them by default). Ruby 3.3 and 3.4 ship an
older json, so Bundler installs a newer one there.

`to_json` has the same limit: an instance that needs more than 100 levels of JSON arrays and objects
raises `JSON::NestingError`. `max_depth:` counts classes, not JSON levels: a class with a list of
itself takes two levels each, so such an instance can be written up to 49 nestings deep. Only input
that did not come from `validate_json` can be deeper.

A gem may set `Adornment::Model.json_reader` to something that reads the text faster (adornment-model-native,
experimental, does it in Rust). It returns an instance or gives up, so results and errors stay the same; the
contract is in `lib/adornment/model/json_reader.rb`. `Adornment::Model.json_writer` is the same the other way: it
writes an output as JSON text, for a framework that asks it to. This gem never does.

## Application objects

`validate` reads a Hash. `validate_attributes` reads what an application has: an ORM row, a Struct, any
object with a public reader per field, or a Hash with Symbol or String keys.

```ruby
class AddressOut
  include Adornment::Model[]

  Field String
  attr_reader :city
end

class OrderOut
  include Adornment::Model[]

  Field Integer
  attr_reader :id

  Field List[AddressOut], default: -> { [] }
  attr_reader :stops
end

OrderOut.validate_attributes(order)                       # => #<OrderOut id=1, stops=[...]>, or a Failure
OrderOut.validate_attributes_to_h(order)                  # => {id: 1, stops: [{city: "Lviv"}]}
OrderOut.cased(:camel).validate_attributes_to_wire(order) # => the same, written in the casing
```

- Nested model classes are read the same way, in lists and maps too. A list may be any object with
  `to_ary` (a loaded association). An instance of the declared class is kept as it is.
- The checks, conversions, defaults and errors are `validate`'s. An attribute the object has no public
  reader for, or that is `Unset`, is a missing one. An error's `input` is read from the object again
  when it is asked for.
- Only declared fields are read, so `extra: :forbid` has nothing to refuse.
- In a Hash, a field is looked up by its Ruby name as a Symbol, then by its `key:` as a String, then by
  its Ruby name as a String.
- What is inside an `Any` or an `AnyOf` is validated as given, not read by its readers.
- Text, numbers, booleans, nil and Arrays have no fields to read: they fail as `model_type`.

With the default engine and `:rules` the object is read and checked in one pass, by methods generated on
their first call; `:plain` first copies it into a Hash, with the same results.

## Errors

`validate` returns a `Failure` for invalid input; `failure.errors` lists every error in input
order (fields as declared, nested errors at their field, then undeclared keys). Each is an
`Adornment::Model::Error`:

| Reader | `to_h` key | What |
|---|---|---|
| `code` | `type` | the error type, a Symbol: `:int_parsing`, `:greater_than`, ... |
| `path` | `loc` | where: `[]` the input, `[:address, :zip]`, `[:tags, 3]`, `[:scores, "math", :"[key]"]` |
| `message` | `msg` | the message: "Input should be greater than 0" |
| `input` | `input` | the value the check failed on, as the input gave it (before any coercion) |
| `ctx` | `ctx` | the check's values, frozen (`{gt: 0}`, `{pattern: "\\A\\d+\\z"}`), or nil: then `to_h` has no `ctx` key |

`input` is read when asked: the Failure keeps a reference to the input (never a copy), and each
error walks its path into it, guided by the class's schema, without calling any method of the
input (odd Hashes are read pair by pair with Hash's own `each_pair`). For `missing` it is the
object the key is missing from; for a map key's own error, the key; for
`validate_json`, the parsed document (the source for `json_type` and `json_invalid`).
`Failure#input` is the input itself. Reading `errors` builds the list on each call; validating
allocates nothing more for it.

| Check | Type | Message | `ctx` |
|---|---|---|---|
| key missing | `missing` | Field required | |
| undeclared key, `extra: :forbid` | `extra_forbidden` | Extra inputs are not permitted | |
| Integer | `int_type`; lax: `int_parsing` (text; all of more than 10 000 characters), `int_from_float` (1.5), `finite_number` (NaN) | Input should be a valid integer[, unable to parse string as an integer] | |
| Float | `float_type`; lax: `float_parsing` (text) | Input should be a valid number[, ...] | |
| Float not finite | `finite_number` | Input should be a finite number | |
| Boolean | `bool_type`; lax: `bool_parsing` (text, or an Integer other than 1 and 0) | Input should be a valid boolean[, unable to interpret input] | |
| String | `string_type` | Input should be a valid string | |
| text not valid UTF-8 | `string_unicode` | Input should be a valid string, unable to parse raw data as a unicode string | |
| Symbol | `symbol_type` (own) | Input should be a valid symbol | |
| Time | `datetime_type`; text: `datetime_parsing` | Input should be a valid datetime[ in the format ISO 8601] | `{format: "ISO 8601"}` (parsing) |
| Date | `date_type`; text: `date_parsing` | Input should be a valid date[ in the format %d/%m/%Y] | `{format: "%d/%m/%Y"}` (parsing) |
| nested class | `model_type` | Input should be a valid dictionary or instance of Address | `{class_name: "Address"}` |
| list / map | `list_type` / `dict_type` | Input should be a valid list / dictionary | |
| `gt:` `ge:` `lt:` `le:` | `greater_than`, `greater_than_equal`, `less_than`, `less_than_equal` | Input should be greater than 0 | `{gt: 0}` |
| `min_length:` `max_length:` | `string_too_short`, `string_too_long` | String should have at least 1 character | `{min_length: 1}` |
| `pattern:` | `string_pattern_mismatch` | String should match pattern '\\A\\d+\\z' | `{pattern: "\\A\\d+\\z"}` (the source) |
| `in:` | `literal_error` | Input should be 'admin' or 'user' | `{expected: "'admin' or 'user'"}` |
| `min_items:` `max_items:` | `too_short`, `too_long` | List should have at least 1 item after validation | `{field_type: "List", min_length: 1}` |
| `min_entries:` `max_entries:` | `too_short`, `too_long` | Dictionary should have at most 5 items after validation | `{field_type: "Dictionary", max_length: 5}` |
| source not JSON / not a String | `json_invalid` / `json_type` | Invalid JSON / JSON input should be a string | `{error: "<parser message>"}` / |
| keys equal after conversion | `duplicate_key` (own) | Key is the same as an earlier key after conversion | |
| deeper than `max_depth:` | `depth_exceeded` (own) | Input is nested deeper than 64 levels | `{max_depth: 64}` |
| pattern past its timeout | `pattern_timeout` (own) | String took too long to match pattern '…' | `{pattern: "…"}` |
| a validator raised | `validator_error` (own) | Validator check_name raised ArgumentError | `{validator: :check_name, error: "ArgumentError"}` |
| `Adornment::Model.error(msg)` | `custom` (or its `code:`) | your message | |

Strict mode gives the `*_type` error whatever the value is, but for text that `validate_json` reads as a Symbol, a
Time or a Date; the lax ones depend on what the value
was. The input itself not being a Hash is `model_type` too, with the message "Input should be a
valid dictionary".

**Notes on the messages:**
- The input's own `model_type` message leaves out "or instance of User": `validate` takes a
  Hash, never an instance. Nested, the message includes it (an instance passes there).
- `too_short` / `too_long` do not report the actual length (no ", not N", no `actual_length` in
  `ctx`): errors are prebuilt, and a count would allocate one per failure.
- `json_type` says "JSON input should be a string" (Ruby has no bytes or bytearray), and
  `json_invalid`'s message is "Invalid JSON" with the parser's message in `ctx[:error]`.
- `symbol_type`, `duplicate_key`, `depth_exceeded`, `pattern_timeout`, `validator_error` and
  `custom` cover Symbols, key conversion, the depth limit, regexp timeouts and validators (a
  raising validator never shows its message here).

## JSON Schema

`User.json_schema` (`mode: :input`, the default) describes what `validate` accepts: a field with
a default is not required, and its literal default is documented, as a request would send it, when JSON can hold it;
`extra: :forbid` adds `additionalProperties: false`. `User.json_schema(mode: :output)` describes
what `to_h` gives: every field is required. Nested classes are `$ref`s under `$defs` (a class
that nests itself refers to `"#"`). The schema is read from the IR only.

| adornment-model | JSON Schema |
|---|---|
| `Integer`, `Float`, `String`, `Symbol`, `Boolean`, `Any` | `integer`, `number`, `string`, `string`, `boolean`, `{}` |
| `Time`, `Date` | `type: string`, `format: date-time` / `date`; other formats: a `description` naming them and an example of each (`:unix` adds `number`). Output: always `date-time` / `date`. Bounds are not shown. |
| `List[T]` | `type: array`, `items` |
| `Map[K, V]` | `type: object`, `additionalProperties` (and `propertyNames` for a constrained `Key[String, ...]`) |
| `Optional[T]` | `type: [T, "null"]` for plain types, else `anyOf [T, {type: null}]` |
| `AnyOf[A, B]` | `anyOf` of its members |
| a Model class | `$ref` to its definition |
| `gt ge lt le` | `exclusiveMinimum minimum exclusiveMaximum maximum` |
| `min_length max_length`, `min_items max_items`, `min_entries max_entries` | `minLength maxLength`, `minItems maxItems`, `minProperties maxProperties` |
| `in:` | `enum` (Symbols as Strings) |
| `pattern:` | `pattern`, as ECMA-262 writes it: `\A` and `\z` as `^` and `$`, `\h` as `[0-9a-fA-F]`. Left out for a Regexp with a flag (`/i`, `/m`, `/x`) or other syntax only Ruby has (`[[:alpha:]]`, `(?>...)`, `a++`): write `/\A[a-zA-Z]+\z/`, not `/\A[a-z]+\z/i`, to have it documented |

### Descriptions

A field and a class can say what they are:

```ruby
class Product
  include Adornment::Model[description: "Something the shop sells."]

  Field String, title: "SKU", description: "Printed on the *label*.", examples: ["A-1", "B-20"]
  attr_reader :sku

  Field Optional[String], default: nil, deprecated: true
  attr_reader :nickname
end

Product.json_schema["description"]       # => "Something the shop sells."
Product.json_schema["properties"]["sku"]
# => {"type" => "string", "title" => "SKU", "description" => "Printed on the *label*.", "examples" => ["A-1", "B-20"]}
```

- `title:` replaces the generated one ("Sku"). `title:` and `description:` are written as they are, Markdown too.
  All four show in both modes and in every casing, beside the `$ref` when the type is a model class.
- `examples:` are values as they are sent. They are not checked against the type, and names in them are not
  renamed in a casing. When the type has a Time or Date with a `format:` in it, `:output` leaves them out: output is
  ISO 8601.
- On a Time or Date with a `format:`, your `description:` replaces the generated one, which is what names the format:
  say it in yours. `examples:` replaces the generated examples.
- A subclass inherits a field with its text, and a `Field` for an inherited name replaces all of it. It does not
  inherit the class's description.
- They describe a field, so they go on the `Field`, not inside `List[...]` or `Map[...]`, nor on a `TypeAdapter`.

### Definitions elsewhere

`Adornment::Model::JSONSchema::Generator.new(prefix:, namer:)` places definitions elsewhere
(`prefix: "#/components/schemas/"`, `namer: ->(klass, mode) { ... }`): `ref(klass, mode)` returns
a `$ref`, `definitions` every definition referenced so far, `node(type_node, mode)` the schema
of one IR type node.

## TypeAdapter

`Adornment::Model::TypeAdapter[type, mode: :lax, casing: :declared, **constraints]` validates one value of a type,
outside a class, with exactly a field's checks, coercions, codes and
messages. The engine makes a validator for the type alone; no class is created.

```ruby
ids = Adornment::Model::TypeAdapter[List[Integer, gt: 0], max_items: 10]
ids.validate(%w[1 2])         # => [1, 2] (frozen)
ids.validate(%w[0 x]).errors  # paths from the value: [0] greater_than, [1] int_parsing
ids.validate!(%w[0])          # raises Adornment::Model::ValidationError
ids.json_schema               # => {"type" => "array", "items" => {...}, "maxItems" => 10}
```

Mistakes raise when it is built, as at a `Field` line. What belongs to a field and not to its type is one:
`default:`, `key:` and the [descriptions](#descriptions). Each error's `input` is read from the
value.

A `Field` already built (`TypeAdapter[field]`, no keywords) gives its type and constraints; its
default is not used, as there is no key to be missing. `validate:` inside the type raises: it names
a method of a class. adornment-api's value parameters are Field subclasses held in its `Params`
annotation and validated this way. Such a subclass answers
`self.attaches? = false` (it keeps no declaration location for a reader it never meets) and
`self.own_frames` (the frames of its own construction, skipped so errors name the user's line).

## Running

The first `validate`, `validate!`, `new` or `schema` compiles the class: its generated methods
replace the stubs, and every later call runs them directly. The default engine generates the
methods of the class's own key style (`keys:`) then, and those of the other one on their first
call: for most classes that is the first `new`. `Adornment::Model.compile_all!` compiles every
class at boot, for both key styles. A `Field` added after compilation raises.

`Adornment::Model[engine: :rules]` (inherited like the other keys), or `Adornment::Model.default_engine =
:rules` for every class that names none, compiles with a second engine, whose results are the same. It is
experimental: its rules are ordinary Ruby classes, one per type, and the methods it generates are short.
Valid input takes as long as with the default engine. A value that has to be converted or refused costs the
call of its rule: such input runs at 0.69 to 0.93 times the default engine's speed, with YJIT at 0.74 to
0.93 times ([BENCHMARKS.md](BENCHMARKS.md)). `Klass.__model_source` shows what either generated.

Instances are frozen. A frozen string is kept; a mutable one is copied and frozen once the input
is valid. The caller's objects are never frozen. `Adornment::Model[frozen: false]` (inherited like
the other keys) leaves the instance itself unfrozen, for an exception class: Ruby sets no backtrace
or cause on a frozen exception when it is raised. Its field values are frozen all the same.

`to_h` dumps the fields as declared: a new Hash, nested DTOs as
Hashes, lists as new Arrays. A nested value or list item is dumped by its *declared* class:
where `User` is declared and an `Admin` instance is held, only `User`'s fields appear. `==`,
`hash` and `inspect` use the stored values (`==` also needs the same class).

`validate_to_h(input)` is `validate(input)` then `to_h` in one call, for input that is validated
only to be serialized (a web response): the Hash
`to_h` would give, or the same Failure `validate` returns. With the default engine it builds no
instance, and it keeps the input's own Strings, Arrays and Hashes where `validate` stores frozen
copies (so the Hash may share them with the input: serialize it, don't keep it). A field whose
custom validators see a list, a map or a nested value, or that holds an `Any`, is validated as
`validate` does and then dumped. The default engine and `:rules` generate these methods on the first
call; the plain engine runs `validate` and `to_h`. `validate_attributes_to_h(object)` is the same for an
[application object](#application-objects).

## Testing

```sh
bundle exec rspec                # conformance (every engine), differential fuzz, unit, codegen layout and allocations, golden source
bundle exec rake golden          # re-record spec/golden/*.txt.gz, the source of both generating engines (only for an intended change to generated code)
ruby benchmarks/check_ratio.rb   # speed gate: codegen >= 0.7x the robust hand-written validator on valid input
ruby benchmarks/check_rules.rb   # speed gate of the rules engine: its speed against codegen's on every case
SEED=random SCHEMAS=1000 bundle exec rspec spec/fuzz/differential_spec.rb   # a new seed (local or nightly)
```

CI (.github/workflows/ci.yml) runs the specs on Ruby 3.3, 3.4, 4.0 and 4.1, with and without YJIT,
with the oldest supported json (2.13.x, or the one that ships with that Ruby when it is newer)
and with the newest json 3.x (`JSON_GEM=oldest|latest`, read by the Gemfile), and checks the
built gem once installed. Pushing a version tag publishes the gem (.github/workflows/release.yml).

The conformance suite (`lib/adornment/model/rspec/engine_conformance.rb`, shipped in the gem) is
the one definition of correct: every engine runs it. The differential spec compares `:codegen` and
`:rules` with the plain reference engine on random schemas and inputs: the same instance, or
the same errors with their codes, paths and messages. Its seed is fixed, so CI runs the same
cases; `SEED=<n>` or `SEED=random` runs others.

Its generator ships in the gem too, for other engines' differential specs (loaded only by
`require "adornment/model/rspec/random_schemas"`): `Adornment::Model::RandomSchemas.new(random,
engine:, features:)`, where `features:` (an engine's `SUPPORTS`) restricts every class it
declares to those IR features. Without `features:` a seed always generates the same schemas.

To contribute, see [CONTRIBUTING.md](CONTRIBUTING.md).

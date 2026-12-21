# adornment-model codegen: proposal (step 1, for approval)

Status: approved 2026-10-21 (answers at the end); phases 1 (flat scalars), 2 (optional
fields, defaults), 3 (nested DTOs) and 4 (lists) are built. The "As built" sections list where
the code differs from the examples below.

## 0. The gem

A new gem, built from scratch: `adornment-model`, required as `adornment/model`, namespace
`Adornment::Model`. It depends on the published adornment-core and json only. Porting
adornment-api to the `validate` / `schema` API is a later, separate step; final naming is
decided then.

### Layout

```
adornment-model/
  adornment-model.gemspec        # depends on adornment-core ~> 0.1 only
  Gemfile                         # gemspec; rspec, rake
  lib/adornment/model.rb         # facade: Model[...], compile_all!, classes, error
  lib/adornment/model/
    version.rb config.rb field.rb validates.rb attach.rb   # declaration
    errors.rb coerce.rb literal.rb                         # runtime support
    emitters.rb compiler.rb class_methods.rb schema.rb     # codegen
  spec/                            # unit, generated-vs-reference, fuzz, golden source
    support/reference.rb           # slow reference interpreter (test-only)
  benchmarks/
    Gemfile                        # gemspec path: ".."; benchmark-ips, dry-schema, dry-struct
    suite.rb  profiles/*.rb
  BENCHMARKS.md
```

The root `adornment` umbrella gem, the root Gemfile and the other gems do not change.

## 1. Declaration and how `Field` hooks into core

```ruby
module Adornment::Model
  class Field
    include Adornment::Annotation[targets: [:instance]]
    attr_reader :type, :constraints
    def initialize(type, **constraints)   # unknown keys / wrong-type constraints raise here,
      @type = type                        # at the Field(...) call, with its own line
      @constraints = Constraints.check!(type, constraints)
    end
    def validate(site) = Attach.check!(site)   # core's attach-time hook, no method_added
  end

  class Validates                           # custom validator, see section 6
    include Adornment::Annotation[targets: [:singleton]]
  end

  DECLARING = Adornment[Field, Validates]   # defines Field(...) / Validates(...) on the includer
end
```

`include Adornment::Model[mode: :lax, extra: :forbid]` returns a `Configuration < Module`
(frozen, validated keys). Its `included(base)` does: `base.include(DECLARING)` (so `Field`
exists only after the include), `base.extend(ClassMethods)`, stores the merged config on the
class. Bare `include Adornment::Model` raises (as core does for bare `Adornment`).

Flow for

```ruby
Field(String, min_length: 1)
attr_reader :name
```

1. `Field(...)` is core's declaration method: builds the frozen `Field`, `Pending.push!`.
2. `attr_reader :name` reaches `ClassMethods#attr_reader` (an override of the macro, not a
   `method_added` hook): if `pending_adornments` holds a `Field` and `names.size != 1`, clear
   them (`verify_adornments!` rescued) and raise `Model::DefinitionError`
   "Field above attr_reader :a, :b: declare one reader per Field". Same override on `attr`;
   `attr_writer` / `attr_accessor` after a `Field` raise "DTOs are immutable".
3. `super` defines the reader; core's `method_added` hook takes the pending `Field` and calls
   `Field#validate(site)`. `Attach.check!` rejects (core wraps as `Adornment::DefinitionError`,
   cause = `Model::DefinitionError`):
   - the class (or any subclass of it) is already compiled (section 2);
   - a reader that is not an `attr_reader`: `site.method.parameters` non-empty, or the method
     has an iseq (`RubyVM::InstructionSequence.of(m)` is nil only for attr/C methods), so
     `Field(...)` above `def name = @name.upcase` is an error — the generated initializer sets
     `@name` directly and a custom reader would silently disagree with it.
4. `Field` with no following reader:
   - another `Field` before a reader: core raises `DuplicateAnnotation` (Field is not repeatable);
   - a constant added (`X = ...`, nested class): core raises `LeftoverAnnotations`;
   - otherwise at compile time (first `validate`, or `compile_all!`): `pending_adornments`
     contains a `Field` → `DefinitionError` "Field(String) declared at user.rb:12 has no
     attr_reader after it". Limitation: pending declarations are fiber-local, so this check sees
     only the compiling fiber (the normal case: class body and first use in one thread).

Field list of a class = parent's list, then `own_annotated_methods` with a `Field`, in
declaration order. A redefined parent field keeps the parent's position and takes the child's
type/constraints (Pydantic behaves the same).

## 2. Compilation

- `ClassMethods` defines stubs `validate`, `validate!`, `new`, `__model_validate_str`,
  `__model_validate_sym`. Each stub calls `__model_compile!` (one global `Monitor`, reentrant so a
  nested class compiles inside its parent's compile), which `class_eval`s the generated source
  on `singleton_class` (and on the class for instance methods), then re-sends the call. The
  generated singleton methods shadow the `ClassMethods` stubs, so every later call is the
  generated method directly.
- `inherited(sub)` (not a definition hook) installs the same stubs on `sub`'s singleton class;
  otherwise `Admin.validate` would hit `User`'s generated method through singleton inheritance.
- `Adornment::Model.compile_all!` compiles every DTO class reachable through `DTO.classes`
  (WeakMap-backed registry), parents first; it also runs the "Field without reader" check.
- **Field after compilation: raise** (recommended over recompiling). Recompiling silently
  replaces methods YJIT already compiled, and subclasses and parents that embedded the old
  schema (nested calls, inherited field lists) would need cascading invalidation. Raising keeps
  "one schema per class, fixed at first use" true. Same rule for re-including
  `Adornment::Model[...]` after compilation.

Constraint values never enter the source: each class gets constants on its singleton class
(`ZIP_RE`, `ROLE_IN`, `P_ADDRESS`, error records), and the source references them by generated
identifiers. Integers/floats/symbols/booleans/nil that do appear are emitted with `inspect`
after an `instance_of?(Integer|Float|Symbol|...)` check; field names are checked against
`/\A[a-z_][a-zA-Z0-9_]*\z/` at declaration (they are attr_reader names anyway). Source is kept
in `User.__model_source`; `class_eval(src, "(adornment-model) User", 1)` so a backtrace reads
`(adornment-model) User:17:in 'validate'` and line 17 of `User.__model_source` is that line.

## 3. Generated code

### Flat (string keys, lax, extra: :forbid)

```ruby
class Address
  include Adornment::Model[mode: :lax]
  Field(String, pattern: /\A\d{5}\z/)
  attr_reader :zip
end

class User
  include Adornment::Model[mode: :lax, extra: :forbid]
  Field(Integer, gt: 0)                       ; attr_reader :id
  Field(String, min_length: 1, max_length: 50); attr_reader :name
  Field(String, in: %w[admin user], default: "user"); attr_reader :role
  Field(Array[String], default: -> { [] })    ; attr_reader :tags   # Array[String] is [String]
  Field(Address, optional: true)              ; attr_reader :address
end
```

`User.__model_source` (string-key method; the symbol-key one is identical with `:id` literals):

```ruby
# constants on User.singleton_class:
#   FAILURE = Adornment::Model::Failure, INVALID = Adornment::Model::INVALID
#   P_ID = [:id].freeze ...                    paths of flat fields
#   E_ID_MISSING = Issue.new(:missing, "is required") ... one frozen record per (field, check)
#   ROLE_IN = Set["admin", "user"].freeze, D_ROLE = "user" (deep-frozen)
#   D_TAGS = <the lambda>, KNOWN = Set["id", "name", "role", "tags", "address"].freeze

def __model_validate_str(input)
  return FAILURE.new(E_ROOT_NOT_HASH_ERRORS) unless ::Hash === input
  errors = nil
  seen = 0

  # id: Integer, gt: 0
  id = input["id"]
  if id.nil? && !input.key?("id")
    (errors ||= {})[P_ID] = E_ID_MISSING
  else
    seen += 1
    id = COERCE.integer(id) unless id.instance_of?(::Integer)   # lax only; strict omits this line
    if !id.instance_of?(::Integer)
      (errors ||= {})[P_ID] = E_ID_TYPE
    elsif !(id > 0)
      (errors ||= {})[P_ID] = E_ID_GT
    end
  end

  # name: String, min_length: 1, max_length: 50
  name = input["name"]
  if name.nil? && !input.key?("name")
    (errors ||= {})[P_NAME] = E_NAME_MISSING
  else
    seen += 1
    if !name.instance_of?(::String)
      (errors ||= {})[P_NAME] = E_NAME_TYPE
    elsif name.length < 1
      (errors ||= {})[P_NAME] = E_NAME_MIN_LENGTH
    elsif name.length > 50
      (errors ||= {})[P_NAME] = E_NAME_MAX_LENGTH
    end
  end

  # role: String, in: ROLE_IN, default: D_ROLE
  role = input["role"]
  if role.nil? && !input.key?("role")
    role = D_ROLE
  else
    seen += 1
    if !role.instance_of?(::String)
      (errors ||= {})[P_ROLE] = E_ROLE_TYPE
    elsif !ROLE_IN.include?(role)
      (errors ||= {})[P_ROLE] = E_ROLE_IN
    end
  end

  # tags: [String], default: D_TAGS   (inlined array loop, see "Arrays" below)
  tags = input["tags"]
  if tags.nil? && !input.key?("tags")
    tags = D_TAGS.call
  else
    seen += 1
    if !tags.instance_of?(::Array)
      (errors ||= {})[P_TAGS] = E_TAGS_TYPE
    else
      i = 0
      n = tags.size
      while i < n
        (errors ||= {})[[:tags, i].freeze] = E_TAGS_ITEM_TYPE unless tags[i].instance_of?(::String)
        i += 1
      end
      tags = tags.frozen? ? tags : tags.dup.freeze
    end
  end

  # address: Address, optional
  address = input["address"]
  if address.nil? && !input.key?("address")
    address = nil
  else
    seen += 1
    unless address.nil?
      address = ::Address.__model_validate_str(address)     # nested: direct generated call
      if address.instance_of?(FAILURE)
        errors = address.merge_into(errors ||= {}, :address)  # [:zip] -> [:address, :zip]
        address = nil
      end
    end
  end

  # extra: :forbid — one integer compare on the valid path; the scan runs only on mismatch
  errors = EXTRA.forbid(input, KNOWN, errors) if seen != input.size

  return FAILURE.new(errors) if errors
  allocate.__model_init(id, name, role, tags, address)
end
```

Instance side (`class_eval` on `User`):

```ruby
def __model_init(id, name, role, tags, address)   # public, but a frozen object rejects a 2nd call
  @id = id; @name = name; @role = role; @tags = tags; @address = address   # fixed order: one shape
  freeze
end

def to_h = { id: @id, name: @name, role: @role, tags: @tags, address: (a = @address) && a.to_h }
```

and the bindings that config bakes in (no runtime branch on `keys:`):

```ruby
alias validate __model_validate_str            # keys: :string (default); :symbol aliases _sym
def validate!(input)
  r = __model_validate_str(input)
  r.instance_of?(FAILURE) ? raise(ValidationError.new(self, r)) : r
end
def new(**fields) = validate!-equivalent over __model_validate_sym(fields)   # User.new(id: 1, ...)
```

`User.new(id: 1, name: "a")` always uses the symbol-key method (kwargs are symbols), whatever
`keys:` says; that is the reason both methods exist.

### Nested (3 levels)

```ruby
class Geo     ; include Adornment::Model[mode: :strict]; Field(Float); attr_reader :lat; end
class Address ; include Adornment::Model[mode: :strict]; Field(Geo);   attr_reader :geo; end
class Customer; include Adornment::Model[mode: :strict]; Field(Address); attr_reader :address; end
```

```ruby
# Customer
def __model_validate_str(input)
  return FAILURE.new(E_ROOT_NOT_HASH_ERRORS) unless ::Hash === input
  errors = nil
  seen = 0
  address = input["address"]
  if address.nil? && !input.key?("address")
    (errors ||= {})[P_ADDRESS] = E_ADDRESS_MISSING
  else
    seen += 1
    address = ::Address.__model_validate_str(address)
    if address.instance_of?(FAILURE)
      errors = address.merge_into(errors ||= {}, :address)
      address = nil
    end
  end
  errors = EXTRA.forbid(input, KNOWN, errors) if seen != input.size
  return FAILURE.new(errors) if errors
  allocate.__model_init(address)
end
```

`Address.__model_validate_str` has the same shape calling `::Geo.__model_validate_str`; Geo's lat
check in strict mode is `lat.instance_of?(::Float) && lat.finite?` with no coercion line. A failing `lat`
surfaces as `{ [:address, :geo, :lat] => Issue(:type, "must be a finite float") }`: each level
allocates one prefixed path on failure, nothing on success. The nested call uses the parent's
key style (one input document); `mode:` and `extra:` stay the nested class's own.
Anonymous nested classes (no constant name) are referenced through a `T_ADDRESS` constant
instead of `::Address`.

### Arrays

`[T]` (what `Array[T]` evaluates to) is a list. Scalar items: the loop above; in lax mode an
item that coerces to a different object starts a copy (`out ||= tags.dup`, `out[i] = x`), so a
valid already-typed array is never copied twice. Nested items: `out = ::Array.new(n)`, each
`out[i] = ::Item.__model_validate_str(x)`, failures merged with prefix `[:items, i]`. The result
array is frozen; a caller's array is never frozen in place (`dup.freeze` if it was not frozen).

### Issues and failures

- `Failure#errors`: `Hash{Array<Symbol|Integer> => Issue}`, frozen; one error per path (the
  first failing check of a field, like Pydantic). `[]` is the root path ("must be a Hash").
- `Issue`: frozen `code` (`:missing`, `:type`, `:gt`, `:min_length`, `:pattern`, `:in`,
  `:extra`, `:custom`) + `message`. Built-in errors are precompiled constants, so a failing flat
  DTO allocates only the errors Hash and the Failure.
- `ValidationError < StandardError` carries the `Failure`.

## 4. The emitter table

```ruby
EMITTERS = {
  ::Integer => Emitter.new(check: "%<v>s.instance_of?(::Integer)", lax: :integer,
                           constraints: %i[gt ge lt le in]),
  ::Float   => Emitter.new(check: "(%<v>s.instance_of?(::Float) && %<v>s.finite?)", lax: :float,
                           constraints: %i[gt ge lt le in]),
  ::String  => Emitter.new(check: "%<v>s.instance_of?(::String)",  lax: nil,
                           constraints: %i[min_length max_length pattern in]),
  ::Symbol  => Emitter.new(check: "%<v>s.instance_of?(::Symbol)",  lax: :symbol,
                           constraints: %i[in]),
  Boolean   => Emitter.new(check: "(true.equal?(%<v>s) || false.equal?(%<v>s))", lax: :boolean,
                           constraints: []),
}.freeze

CONSTRAINTS = {           # constraint => [code, condition template, message template]
  gt:         [:gt,         "%<v>s > %<c>s",               "must be greater than %<c>s"],
  ge:         [:ge,         "%<v>s >= %<c>s",              "must be at least %<c>s"],
  lt:         [:lt,         "%<v>s < %<c>s",               "must be less than %<c>s"],
  le:         [:le,         "%<v>s <= %<c>s",              "must be at most %<c>s"],
  min_length: [:min_length, "%<v>s.length >= %<c>s",       "length must be at least %<c>s"],
  max_length: [:max_length, "%<v>s.length <= %<c>s",       "length must be at most %<c>s"],
  pattern:    [:pattern,    "%<k>s.match?(%<v>s)",         "must match %<src>s"],   # %<k>s = constant
  in:         [:in,         "%<k>s.include?(%<v>s)",       "must be one of %<list>s"],
}.freeze
```

Shape-level emitters (one each, no duplicated bodies): `field` (read / missing / default /
optional / seen, wraps a value emitter), `scalar` (type check + lax line + constraint chain),
`nested` (direct call + merge), `list` (loop over an item emitter: scalar or nested). Dispatch
is `EMITTERS.fetch(type)` for scalars, `Model.model?(type)` → nested, `Array` of one → list.
`%<c>s` is filled only with `Literal.emit(value)` (Integer/Float/true/false/nil/Symbol
`inspect`, anything else raises); regexes and `in:` sets always go through a constant.
Lax coercion (`COERCE.integer`, …) is a module function called only when the inline type
check fails, so valid, already-typed input never leaves the generated method.

`Boolean` is `Adornment::Model::Boolean`, visible in Model class bodies through an included
constants module.

### Lax and strict

Lax accepts form-style text (question 5):

| type | strict accepts | lax also accepts |
|---|---|---|
| Integer | Integer | integral finite Float; `/\A[+-]?[0-9]+\z/` String |
| Float | finite Float | Integer (→ `to_f`); `Coerce::FLOAT_TEXT` String |
| Boolean | true, false | `true 1 on yes` / `false 0 off no` String, case-insensitive |
| Symbol | Symbol | String (→ `to_sym`) |
| String | String | nothing more (no number → string coercion) |

## 5. Defaults, optional, immutability

- No `default:` and no `optional:` → required.
- `optional: true` → missing or `nil` gives `nil` (or the default when there is one).
- `default: value` is deep-frozen once (`Adornment.immutable_copy`) and shared: zero
  allocations. `default: -> { ... }` is called on a missing key only; it is the one user proc
  call in generated code and is documented as such (`default: []` is faster and equivalent).
- Instances are frozen and arrays the validator returns are frozen. String values are not
  copied (copying would cost one allocation per string field); pass
  `JSON.parse(text, freeze: true)` for fully frozen values (question 3).

## 6. Custom validators (slow-path escape hatch)

```ruby
class User
  Validates(:name)                         # singleton-method annotation, after built-ins pass
  def self.normalize_name(value) = value.strip.empty? ? Model.error("must not be blank") : value.strip
end
```

Emitted inside the field's `else` branch after the constraint chain, only when no built-in
check failed:

```ruby
    else
      name = normalize_name(name)                   # direct singleton call, no proc
      (errors ||= {})[P_NAME] = name if name.instance_of?(ERROR)
    end
```

Contract: return the (possibly transformed) value, or a `Model.error(msg)` (code `:custom`).
Exceptions propagate (they are bugs, not validation results). Inherited by subclasses; a child
may add its own. Model-level (cross-field) validators: not in this round.

(Superseded 2026-10-22: a raising validator is a `validator_error` Failure, see "As built: custom
validators".)

## 7. Inheritance and config

(Built in phase 5; see "As built (phase 5)" for the rules as decided.)

- `class Admin < User` inherits fields and config; `inherited` installs stubs so `Admin` gets its
  own generated methods, which inline all of `User`'s field code (no `super` call into the parent
  validator: one monomorphic method per class).
- Config override: `include Adornment::Model[extra: :ignore]` inside the child merges over the
  parent's config; only before compilation.
- `extra: :ignore` emits no `seen` counter and no extra check at all.

## 8. Schema

`User.schema` → frozen plain data, computed at compile:

```ruby
{ name: "User", config: { mode: :lax, extra: :forbid, keys: :string },
  fields: [
    { name: :id, type: Integer, required: true, constraints: { gt: 0 } },
    { name: :tags, type: [String], required: false, default: :proc },
    { name: :address, type: Address, required: false, optional: true }, ...] }
```

## 9. Correctness

The oracle, in `spec/`:

- **Reference interpreter** (`spec/support/reference.rb`, test-only): walks `User.schema` with
   case/when and plain recursion. Randomized spec: inputs generated from the schema (valid, one
   mutation, missing, extra, wrong key style, lax-coercible text), seeded `Random`, seed printed
   and settable with `SEED=`. Generated validator and reference must return the same `to_h` or
   the same error set (paths and codes).

## 10. Benchmarks

`benchmarks/` has its own Gemfile (benchmark-ips, dry-schema, dry-struct, dry-types), so the
gem's Gemfile gains no runtime dependency. Profiles: flat / nested-3 / array-1000, each valid
and invalid, YJIT on and off. Competitors:

- adornment-model (this gem);
- dry-schema + dry-struct;
- hand-written plain Ruby: the "ideal" baseline.

Allocations via `GC.stat(:total_allocated_objects)` delta for every competitor. Spec: a valid
flat DTO with all keys given allocates ≤ **1** object (the instance). The allocation route
(`allocate.__model_init` vs generated `initialize` + `new`; Ruby 4.0's `opt_new` may make `new` as
fast) is decided by a phase-1 measurement and recorded in BENCHMARKS.md. Local runs on 4.0.5;
3.3 and 3.4 via Docker, as for the other gems.

## As built (phase 1)

Where the phase-1 code differs from, or adds to, the sections above:

- **Reading keys:** `v = input["id"]`, then `v.nil? && !input.key?("id")` for a missing key.
  `fetch(key, MISSING)` was measured slower: it is a dynamic C-function call under YJIT
  (BENCHMARKS.md). The `MISSING` constant is gone.
- **String copies** happen after `return FAILURE.new(errors) if errors`, just before
  `allocate.__model_init`. Invalid input never copies, so it allocates exactly the errors Hash and
  the `Failure`.
- **Record name:** the per-check record is `Issue` (code, message), not `Error`.
- **Defaults:** `mode: :lax, extra: :ignore, keys: :string` (Pydantic's defaults).
- **Coercion tables:** `Coerce::LAX` / `Coerce::STRICT` (empty), selected by `Coerce::TABLES[mode]`.
  Each coercer is a module whose `coerce(value)` returns the value or `INVALID`. Lax String also
  takes String subclasses and Symbols. Lax Boolean compares
  ASCII case-insensitively without allocating.
- **Undeclared keys** are reported under the key as the input spelled it, and never replace a
  field's own issue at the same path (`:id` beside the field `id` under `keys: :string`).
- **Field names** must match `/\A[a-z_][a-zA-Z0-9_]*\z/` and must not replace a public `Object`
  or `InstanceMethods` method (`class`, `hash`, `to_h`, ...) or start with `__model`. Keywords (`if`, `end`) and
  names of generated locals (`input`, `errors`) are fine: locals are `v0`, `v1`, ...
- **A `Field` must annotate an `attr_reader` of its own name:** a `def`, an alias or a reader with
  parameters is rejected.
- **Pending declarations at compile time:** any declaration still pending raises (not only a
  `Field`), because it would attach to a generated method.
- **Inheritance** raises `DefinitionError` until phase 5.
- **Validators:** core already supports annotations on singleton methods (`def self.x` and
  `class << self`, through `singleton_method_added`), so `Validates(:field)` needs no core change.

## As built (phase 2: optional fields and defaults)

- **Missing key:** the default (a literal constant, or `::Adornment.immutable_copy(factory.call)`),
  else `nil` with `optional: true`, else `:missing`.
- **Explicit `nil`:** kept with `optional: true`; otherwise a `:type` issue, even when the field has
  a default (Pydantic does the same).
- **Literal defaults** are checked at the `Field(...)` line: the type's exact check, and every
  constraint, using the same condition templates the generator emits (`Emitters.holds?`,
  evaluated once). `nil` needs `optional: true`. Factories must take no arguments; their results
  are deep-frozen and not checked.
- **Generated shapes:**
  - required: `if v.nil? && !input.key?(k)`;
  - optional: `if v.nil?`, then `key?` only to tell a present `nil` (counted for
    `extra: :forbid`) from a missing key (the default).
  The valid path with every key given is unchanged from phase 1.
- **Schema:** each field has `required:` and `optional:`, and `default:` or `default_factory:` only
  when declared.
- **Failure storage:** unchanged (Hash of path Arrays); the Array-of-Errors alternative is in
  [failure-storage-proposal.md](failure-storage-proposal.md), for a decision before phase 3.

## As built (phase 3: nested DTOs)

- `Field(Address)` with `Address` a Model class. Options: `optional:`, `default:` (an
  `Address` instance, or a factory); no constraints.
- **Generated code:**
  ```ruby
  unless v1.instance_of?(MODEL_T[4])                 # an Address instance passes as it is
    v1 = MODEL_T[4].__model_validate_str(v1)           # the class through the table, parent's key style
    if v1.instance_of?(MODEL_FAILURE)
      (errors ||= []) << MODEL_NESTED.new(MODEL_T[5], nil, v1)   # one node, path prefix [:address]
      v1 = nil
    end
  end
  ```
  The nested class is referenced through the table, never by name.
- **Each class keeps its own `mode:` and `extra:`**; the key style is the parent's (one input
  document).
- **A value that is not a Hash** fails with the nested class's shared root failure, reported at
  the field's path: `[:address]`, "must be a Hash".
- **Compilation:** a parent compiles its nested classes first, so their definition errors
  surface at the parent's first use. A class nested in itself (directly or through others)
  compiles once: a `@__model_compiling` mark stops the recursion. Validating deeply recursive
  input has no depth limit (as plain Ruby recursion).
- **Failures:** the Array-of-Errors storage of
  [failure-storage-proposal.md](failure-storage-proposal.md), adopted at the start of this phase.

## Robustness: `validate` never raises, never returns a wrong result (2026-10-22)

The invariant, for any input value: `validate` returns a DTO whose fields hold only values of
their declared types, or a Failure that renders. It never raises. `validate!` raises only
`ValidationError`. The review's findings (docs/app-review-2026-10-22.md, R1–R3) were cases of
it; each fix is its own commit.

**Rules the generated code and coercers follow:**
- **Types** are tested with `Module#===` (`Integer === v`), never a method of the value
  (`ada33fd`).
  - Integer, Float and Symbol cannot have instantiable subclasses, so `===` is exact.
  - A String is exact when `String === v && v.instance_of?(String)`. An Array or Hash subclass
    is copied in C (`Array.new`, `Hash#each_pair` bound) before it is read. A nested DTO
    passes when `SomeDTO === v`.
- **No method of the value** is called to test for nil: `(v ? false : v.nil?)`. A truthy value
  costs no call; a falsy one is nil or false (`8a745c1`, `3a23a98`).
- **R1** (`284df70`): after the Float type check and any coercion, a non-finite value is
  `not_finite`: `10**400`, `"1e400"`, Infinity, NaN, in both modes.
- **R2** (`273f2c9`, hardened in `1010521`): one entry guard per object. The fast path runs
  only for an exact Hash with no default, no default proc and no identity comparison, and
  each is tested without trusting the caller's objects. Anything else is copied pair by pair:
  String keys plain, Symbols kept, other keys wrapped by identity, never re-hashed.
- **R3** (`1010521`): text is ASCII-only or valid UTF-8.
  - String fields and items: `invalid_encoding`, before lengths, patterns and `in:`; a
    subclass or Symbol is copied first.
  - Lax coercers check text before any regexp, `Float()` or `to_sym`.
  - Messages render keys that are not text with `dump`, and object keys by class.

**Measured** (YJIT, A/B against the commit before each change):

| change | flat valid (frozen) | flat valid (mutable) | nested valid |
|---|---|---|---|
| `Module#===` checks | −3.8% | — | −3.5% |
| R2 entry guard | −2.5% | within noise | −12.5% (one guard per object) |
| R3 text check | −4.8% | −2.9% | −1.9% |

In the interpreter the same changes cost more. The speed gate after them: under YJIT every valid
case passes (lowest 0.78, nested with frozen strings). In the interpreter, both nested cases
**fail** (0.66 and 0.62). The plain baseline does none of these checks.

**Limits** (deliberate, measured): a String, Array or Hash *subclass that overrides
`instance_of?` itself* passes as exact, because the dispatch-free test
(`Kernel#class` through `bind_call`) costs ~70 ns per check. Such a subclass is code in the
caller's process, not input data. `Failure#to_h` hashes error paths, so an undeclared key whose
own `hash` raises makes `to_h` raise; `errors`, `messages` and `validate!` do not.

**Evidence:**
- `spec/model/fuzz_spec.rb`: hostile values in every position, alone and in random
  combinations; 1,248 positional cases, of which 82 give DTOs that are checked field by field.
- `spec/model/robustness_spec.rb`, `spec/model/type_checks_spec.rb`.
- A mutation control for each guard; 152 examples on 4.0.5, 3.3 and 3.4, interpreter and YJIT.

## Threat model (2026-10-22)

**Wire inputs: fully covered.** Values that reach the process as bytes and come out of a
parser: JSON (`JSON.parse`, or `validate_json`, which parses itself), Rack params
(`Rack::Utils.parse_nested_query`, form and multipart bodies), and the like. They are plain
Hashes and Arrays, Strings with any bytes in any encoding, Integers of any size, Floats
(including what `1e400` parses to), `true`, `false` and `nil`, nested to any depth the parser
allows. For every such value in every position, `validate` returns a correct DTO or a Failure
and never raises. Evidence: the fuzz spec, the randomized spec against the reference
interpreter, and the `validate_json` differential spec.
- Hash subclasses are read through a plain copy: Sinatra's `IndifferentHash`,
  `HashWithIndifferentAccess`, and Rack's own nested params. Rack 3.2.7's
  `parse_nested_query("b[c]=x")` returns a plain Hash, but its `"b"` is a
  `Rack::QueryParser::Params < Hash` (checked 2026-10-22). So every nested object from Rack
  costs one copy; the adornment-api port should measure that.
  - **Later option (recorded 2026-10-22, not implemented):** a verified allowlist of Hash
    subclasses that may take the fast path without a copy. A class qualifies only if `[]`,
    `key?`, `default`, `default_proc` and `compare_by_identity?` are all owned by Hash itself.
    This would be checked when the class is listed (`instance_method(name).owner == Hash`) and
    again cheaply per call (the exact class, by identity, in a frozen set). Anything else keeps
    the copy. `Rack::QueryParser::Params` is the case that motivates it.
- A non-Hash (`ActionController::Parameters`, a multipart upload's file object) is a type error.

**Deliberately malicious in-process objects: best-effort.** An object built by code running
in the process can lie about itself: a subclass that overrides `instance_of?`, or an object
whose methods raise or return anything.
- `validate` calls no method of an input value to decide its type, its nil-ness or whether a
  Hash may be read directly. The fuzz spec feeds liars and raisers into every position.
- The documented gaps are under "Robustness", Limits: a String, Array or Hash subclass that
  overrides `instance_of?`, and `Failure#to_h` on a key whose `hash` raises.
- Such objects are code the application chose to pass in, and that code can already do anything.

**Out of scope:**
- **Input size:** request size limits belong to the server. `max_items:` is checked before
  any item is looked at.
- **Pattern cost:** the cost of a declared `pattern:` is the application's; Ruby's
  `Regexp.timeout` applies.
- **Declarations:** class bodies are trusted code. Even so, declared values cannot reach the
  generated source ("Codegen safety").

## The IR (2026-10-22)

`User.schema` is the compiled schema, `Adornment::Model::IR` (lib/adornment/model/ir.rb):
deep-frozen plain data holding fields, type kinds (`:integer`, `:float`, `:string`, `:symbol`,
`:boolean`, `:dto` with its class, `:list` with its item type and item constraints),
constraints as declared, defaults, config and `recursive:`. It is built from the annotations
once per compilation and is the only input of the Ruby backend (`Compiler`).

Ruby-codegen details stay in the backend: emitter records, templates, `MODEL_T` slots, coercer
modules (the coercion tables are keyed by kind), the Sets built for `in:`. A native backend could
read the same IR. `spec/model/ir_spec.rb` checks that the IR is plain frozen data with no such
details, and that `ir.rb` is the only file that reads the annotations.

## As built (phase 4: lists)

- **Declaring:** `Field([T], min_items:, max_items:, **item_constraints)`, where `Array[T]` is `[T]`
  and `T` is a scalar type or a Model class. A list's own constraints are `min_items` /
  `max_items`; every other constraint applies to each item and is checked against the item
  type (`Field([String], max_length: 20)`). Lists of lists are rejected for now.
- **Generated code:** the Array check, then `max_items` and `min_items` *before any item is
  looked at*, then one inlined `while` loop with locals `i<n>`, `n<n>`, `x<n>`, `o<n>`:
  - **Scalar items** run the same check chain as a scalar field. A failing item appends
    `Nested(path, i, item_error)`, a precompiled Error with path `[]`, so the path is built on
    read: `[:tags, 3]`.
  - **Copies:** the caller's Array is reused when it is frozen and no item changed. A coerced
    item or a mutable string starts a copy (`(o ||= v.dup)[i] = ...`), and a mutable Array is
    copied once and frozen. The caller's Array and strings are never frozen.
  - **Nested DTO items** go through the item class's generated method (an instance passes as it
    is) into a new frozen Array. A failing item is one `Nested(path, i, failure)` node.
- **Recursion:** a class with a list of itself (a tree) is recursive; the depth goes down by one
  per item call, as for nested fields.
- **Defaults:**
  - a literal list is deep-frozen and shared, checked against `min_items` / `max_items` and,
    item by item, against the item type and item constraints;
  - a factory's list is copied when it is mutable (never frozen in place).
- **IR:** `type: { kind: :list, item: { kind: :string, constraints: { max_length: 20 } } }`,
  field `constraints: { min_items:, max_items: }`.

## Recursion depth (`max_depth:`, 2026-10-22)

**Which classes are recursive.** At compile time, a class is recursive when it can reach
itself through the types of its nested fields: `Compiler.recursive?` walks the nested field
types of each class. Covered: a class nested in itself, mutual recursion A → B → A.

**Generated code of a recursive class** (and only such a class):

```ruby
def self.__model_validate_str(input, depth = 0)
  return MODEL_T[0] if depth > 64 # depth_exceeded
  ...
  v1 = MODEL_T[4].__model_validate_str(v1, depth + 1)   # only into another recursive class
```

- `max_depth:` comes from the recursive class's own configuration: an Integer in **1..256**,
  default 64. It is how many times the class may nest inside itself.
- Deeper input returns a shared, precompiled failure: `depth_exceeded` at the path where the
  limit was crossed, instead of a SystemStackError.
- **Why 256** (corrected 2026-10-22; the first version accepted up to 10_000). Validation
  recurses in Ruby, one frame per level, and reading the errors recurses through the nodes.
  The range was wrong, as `docs/app-review-2026-10-22.md` (R4) reported: `max_depth: 10_000`
  overflowed on 10,000-level input. Measured on Ruby 4.0.5, interpreter and YJIT alike except
  where noted:

  | depth | main thread | Thread | Fiber |
  |---|---|---|---|
  | 300 | ok | ok | ok |
  | 500 | ok | ok | SystemStackError |
  | 1,000 | ok | SystemStackError (interpreter); ok (YJIT) | SystemStackError |
  | 3,000 | SystemStackError | | |

  A Fiber's default stack (fiber-based servers) is the smallest. 256 leaves room for the
  caller's own frames. `spec/model/recursion_spec.rb` runs the cap inside a Fiber and a Thread.
  Deeper recursive data would need an explicit-stack validator, which is not planned.
- A non-recursive class calling into a recursive one starts it at 0.
- **Classes outside any cycle get no depth parameter and no check.** Their generated source is
  byte-identical to the phase-3 commit (checked by diff).

**Measured** (YJIT, 6 alternating runs each, A/B against the phase-3 commit):

| case | phase 3 | with `max_depth` | difference |
|---|---|---|---|
| nested profile, valid, non-recursive classes | 5.54M i/s | 5.45M i/s | −1.6%: run noise, the source is identical |
| recursive class, 10 levels, valid | 2.23M i/s | 2.19M i/s | −1.4%: the check and the extra argument |

**Control:** with the check removed, the 100,000-level input of `spec/model/recursion_spec.rb`
raises SystemStackError. With the check, it returns `depth_exceeded` at depth 65.

## Codegen safety (audit, 2026-10-22)

Rule: only checked identifiers and finite Integer/Float literals are printed into generated
source. Every other value is referenced through `MODEL_T`, one frozen Array per class, as
`MODEL_T[index]`.

| interpolation point | what it accepts | how it is checked |
|---|---|---|
| `@name` ivars, comments `# name: ...`, key literals `"name"` / `:name` | field names | `/\A[a-z_][a-zA-Z0-9_]*\z/`: at `attr_reader` (before Ruby's own check), at attach (`Attach.check!`), and again in the compiler |
| `v0`, `v1`, ..., `MODEL_T[3]` | indexes | Integers the compiler counts |
| `> 0`, `<= 150`, `length >= 1` | constraint numbers | `instance_of?(Integer)` / finite `instance_of?(Float)`, and the printed text must match the literal grammar (`Literal.emit`), so a redefined `Integer#inspect` / `Float#inspect` cannot inject code |
| check and constraint templates, `mode/extra/keys` in the header comment, option names and emitter keys in comments | this gem's frozen tables | never from the user; the type's own `inspect` and the class's `name`/`inspect` are never printed |
| paths, issues and messages, `in:` sets, regexps, defaults and factories, coercers, the known-key sets | anything | stored in `MODEL_T`, never printed |

Defense in depth: `Compiler.safe_source?` runs on every compilation and rejects any generated
source containing a quote, a backquote, a `%` literal or a heredoc, with one exception.

**The one exception to "strings and symbols go through the table": key literals** (accepted
2026-10-22). The guard allows exactly these two forms, and only for the class's own declared
field names:

```ruby
input["<name>"]          input.key?("<name>")      # <name>: a declared field, matching /\A[a-z_][a-zA-Z0-9_]*\z/
```

How it checks:

1. every declared name must match the identifier grammar (checked again here, after
   `attr_reader`, attach and the compiler);
2. it removes exactly those occurrences, with the regexp
   `(?<=\binput\[)"(name1|name2|…)"(?=\])|(?<=\binput\.key\?\()"(name1|name2|…)"(?=\))`,
   names escaped;
3. any quote, backquote, `%` literal or heredoc left in the source fails it.

`spec/model/codegen_safety_spec.rb` ("the final source guard") shows these still fail:
- a bare `"id"`;
- an undeclared name;
- a second literal next to an allowed one;
- spacing variants (`input[ "id"]`);
- other receivers (`foo_input["id"]`);
- `fetch` and two-argument `key?`;
- non-identifier names, even in the allowed places;
- `'`, `` ` ``, `%q`, `%w`, `<<~` and `"#{}"`.

Three mutation controls each widen the rule (any identifier anywhere, any identifier in the
allowed places, no grammar check on names), and each one is caught.

Why the exception: `input["id"]`
compiles to `opt_aref_with`, one specialized Hash lookup. `input[MODEL_T[0]]` is a constant
lookup, then an Array index, then the lookup: it measured ~20% slower on valid flat input under
YJIT (A/B against the phase-1 code: 7.6M → 6.0M i/s), and the "defaults used" case fell below the
speed gate (0.46x plain). The key text is the field name itself, checked against the identifier
grammar, so it cannot contain a quote, a backslash or `#{`.

**Where the constants live.** `MODEL_T` and this gem's helpers (`MODEL_INVALID`, `MODEL_FAILURE`, ...)
are private constants of the DTO class, and the generated methods are `def self.` methods. With
constants on the singleton class read from a `class << self` body, YJIT cannot embed the
constant cache, measured ~25% slower. DTO classes therefore reserve constants starting with
`MODEL_`; a clash is a DefinitionError. Net effect of the audit on valid flat input (YJIT, frozen
strings, A/B against the phase-1 commit): 7.7M → 8.6M i/s.

**Hostile-input spec:** `spec/model/codegen_safety_spec.rb` covers:
- field names with quotes and newlines (above `attr_reader`, through `define_method` and `alias_method`);
- a class overriding `name`/`inspect`, and a field type overriding `inspect`;
- fake numbers, NaN and Infinity;
- a redefined `Float#inspect`;
- regexps, `in:` members, String and Symbol defaults containing Ruby code;
- the source guard itself, and the reserved constants.

Six mutation controls, each removing one guard, are each caught by it.

## Default factories (policy, 2026-10-22)

`default: -> { ... }` results pass through `Adornment.immutable_copy`, which never mutates or
freezes its argument:

- a String, Array, Hash or Set that is already deeply frozen (`Ractor.shareable?`) is used as it is;
- a mutable one is copied and deep-frozen; the factory's object, shared or fresh, is untouched;
- any other object (a `Time`, a custom class) is kept by reference, unfrozen. The instance is
  frozen; such a value is only as immutable as its class.

Cost, measured with the allocation spec:

| factory returns | objects per validate |
|---|---|
| a frozen String (`-> { "x" }`) | 1 (the instance) |
| a mutable String (`-> { String.new("x") }`) | 3 (the String, its frozen copy, the instance) |

Why not freeze the result in place: it costs one object less for fresh results, but a factory that
returns a shared object (`-> { CONFIG[:name] }`) would freeze the caller's object. Checking
whether it is fresh is not possible. Guidance in the README: prefer a literal default (shared,
free); a factory should return frozen values when it can (`SecureRandom.uuid.freeze`).

`spec/model/defaults_spec.rb` shows that a shared mutable String returned by a factory is
never frozen and the DTO gets a copy, and that a frozen result is used as it is. Containers get
the same treatment when arrays arrive (phase 4).

## As built (phase 5: inheritance, 2026-10-22)

The rules (decided 2026-10-22):
- **Fields:** a child's fields are its parent's, in their order, then its own. A redeclared
  field (`Field(...)` + `attr_reader` for an inherited name) replaces the parent's entirely:
  type, constraints, default, `optional:`. Nothing is merged, and the field keeps the parent's
  position. New fields are appended in declaration order.
- **Definition errors:**
  - An `attr_reader` for an inherited name without a `Field` above it raises at once.
  - A `def`, `undef_method` or `private` of an inherited field's reader raises when the class
    compiles. Removing a field is not supported.
- **Config:** inherited. `include Adornment::Model[...]` stores only the class's own keys, and
  `model_config` merges them over the parent's when read, so at compilation. Two includes in one
  class merge too.
- **Locking:** compiling a class compiles its ancestors first. Their own checks then apply: a
  `Field` or an `include Adornment::Model[...]` added to an ancestor afterwards raises
  ("already compiled").
- **Generated code:** each class has its own.
  - `inherited` defines the stubs (`ClassMethods::STUBS`) on the subclass's singleton class,
    which sits before the parent's generated methods in the singleton chain, and registers
    the subclass.
  - The child's generated methods inline all of its fields; they make no call into the
    parent's validator.
  - `spec/model/inheritance_spec.rb` traces method calls: `Person.validate` runs only
    `(adornment-model) Person` code and `Staff.validate` only `Staff`'s, in either compile
    order and for a child defined after its parent compiled.
- **IR:** `IR.lineage` lists the DTO classes from the root down. `IR.declared` merges their own
  `Field`s by name: a Ruby Hash keeps a key's position when it is reassigned. The backend is
  unchanged: it reads the flattened `fields`.
- **Nesting:** `Field(User)` takes an `Admin` instance as it is (`User === admin`), as Pydantic
  does. A parent may nest its own subclass; that makes the subclass recursive (it inherits the
  field).

**Evidence:**
- The unit spec.
- Random parent/child pairs against the reference interpreter. These check the child's field
  order and config, and the parent's results after the child exists. The parent is compiled
  first in half of the pairs.
- A subclass in the fuzz spec.
- Mutation controls: no stubs, no registration, ancestors not compiled, no reader check, no
  `attr_reader` check, an override moved to the end, the parent's config ignored, own fields
  only, a re-include replacing earlier keys. All are caught.

## validate_json (2026-10-22)

`validate_json(source)` = `validate(JSON.parse(source))` for the class's key style, never
raising. It is generated as `validate_json` (parse step: `JSONInput.parse`) plus two trusted
validators, `__model_json_str` and `__model_json_sym`. Nested classes are called through their own
`__model_json_*`.
- **What the trusted variant drops:** the entry guard (only `Hash === input` is left), the
  Array subclass copy, the `instance_of?(String)` exactness test, and the "already an
  instance" test for nested DTOs. JSON.parse returns exact Hashes, Arrays and Strings and
  never DTO instances.
- **What it keeps:** the text check. Probe on json 2.7.2 (Ruby 3.3), 2.9.1 (3.4) and 3.1.0
  (4.0.5): raw broken bytes in a value or a key come back as UTF-8 Strings that are not valid
  (`"\xFF"`, `"ab\xC3"`, overlong, CESU surrogates), on all three. A lone `\udc00` escape
  does too on 2.7 and 2.9 (and on 2.18, Ruby 4.0's default json, checked later); 3.1 rejects
  it, and all three reject a lone `\ud800`. A binary
  source with broken bytes passes them through. A US-ASCII source with a high byte raises
  `Encoding::InvalidByteSequenceError` on 2.9 and 3.1, and passes the byte through on 2.7.
- **Errors:** a source that is not a String, `JSON::ParserError` (including nesting beyond
  `max_nesting`, 100) and `EncodingError` all give one shared `invalid_json` Failure. A String
  subclass is copied in C first, so none of its methods run.
- **Duplicate keys:** json ≥ 3.0 raises (so `invalid_json`); 2.x keeps the last one (2.18 warns
  per duplicate when deprecation warnings are on). The gem passes
  no option, so `validate_json` agrees with `validate(JSON.parse(source))` on each version.
- **Speed:** BENCHMARKS.md, "validate_json": 0.94–1.19x of parse + validate. JSON.parse
  dominates.
- **Evidence:**
  - `spec/model/json_spec.rb`.
  - A differential spec: random inputs' JSON forms through `validate_json` against `validate`
    of the parsed document.
  - A fuzz example with hostile arguments, spliced odd text and numbers, and byte-flipped,
    cut and spliced documents.
  - Controls: no text check in the trusted variant, a trusted String check that accepts
    anything, nested calls to the untrusted method, no EncodingError rescue, no subclass copy,
    no String check, symbol keys ignored. All are caught.
  - The suite also ran in Docker with the default json pinned (2.7.2 on 3.3, 2.9.1 on 3.4).

## Serialization by declared type (2026-10-22)

`to_h` is the dump. It returns a new Hash of the fields; a nested DTO and each DTO list item go
through the **declared** class's generated `__model_dump`, never the value's own class or
`to_h`. A field declared `User` that holds an `Admin` therefore dumps `User`'s fields only, as
in Pydantic v2's default (`serialize_as_any=False`).
- **Reading fields:** `__model_dump(dto)` reads each field with its reader. Readers are always
  `attr_reader`s: `Attach` rejects a `def` after a `Field`, and `IR.check_reader!` rejects a
  subclass's redefinition. A value that is not an instance of the declared class is kept as it
  is (a subclass may redeclare the field with another type).
- **Shapes:** lists come back as new Arrays; scalars are the stored frozen values. `==`, `hash`
  and `inspect` use the stored values, not the dump.
- **Evidence:**
  - `spec/model/serialization_spec.rb`, with a `secret` field that must never appear.
  - The randomized spec compares every valid result's `to_h` with `Reference.dump`, which reads
    ivars by the declared schemas. Its inputs sometimes hold instances of a subclass with a field
    of its own, and that field is checked absent at every depth.
  - The fuzz spec calls `to_h` on every DTO it gets.
  - Controls: nested dumped by the value's class, items by their own `to_h`, nested left as an
    instance, no type guard, a shared scalar list, `to_h` from stored values, a missing subclass
    stub. All are caught; the last by a spec that every generated singleton method has a stub.

## As built: custom validators (2026-10-22)

- **Declaring:** `Validates(:field, ...)` is a singleton-method annotation (core target
  `:singleton`). Its `validate(site)` checks that the owner is an uncompiled Model class and that
  the method takes the value as its one argument.
  - The IR gets `validators:` (method names in run order) on each validated field.
    `IR.validators` walks the lineage; the nearest `Validates` on a method wins.
  - At compilation, an unknown field name, a removed method or a wrong arity (also a
    subclass's redefinition) is a DefinitionError.
- **When it runs:** only in the field's present, non-nil branch, after its own checks recorded
  no error. The generated code compares the error count before and after them. A String is
  frozen first (a copy), so a validator never sees the caller's mutable object.
- **What it returns:** `Validators.run(self, names, value)` calls each method on the class by
  name (private ones too). The first `CustomError` (`Model.error(message, code:)`) stops the
  chain. The kept value goes through `Adornment.immutable_copy`, and is not checked again (as
  Pydantic's after validators).
- **Inheritance:** by field name; a subclass replaces a validator by redefining its method,
  since the call is by name on `self`.
- **Raising:** anything raised becomes `validator_error`, `"validator <method> raised
  <Class>"`. The class is named through `Module#name` and `Kernel#class`, and the message is
  never shown. `SignalException` (Interrupt included), `SystemExit` and `NoMemoryError`
  propagate: they stop the process, not the input.
- **Cost:** classes without validators get byte-identical code.
- **Evidence:**
  - `spec/model/validators_spec.rb`.
  - The reference interpreter runs validators by the IR, with its own rescue.
  - Random validators (keep, reject, raise, transform, one or two per field), and random
    child redefinitions of a parent's validator method. Every run sees hundreds of each outcome.
  - The fuzz spec's classes have validators, one of which raises an exception whose own methods
    raise.
  - 13 mutation controls, all caught.

## The golden source (2026-10-22)

`spec/golden_spec.rb` checks that the generated source is byte-identical to
`spec/golden/generated_sources.txt.gz`.
- **What it covers:** 576 classes, every class the specs compile plus the benchmark profiles'
  classes.
- **How it records:** a deterministic rspec run (`--seed 1`, `SEED=1`, smaller random sizes;
  spec/support/golden.rb), whose vacuity floors scale with the run's size.
- **How it matches:** each class by the example that compiled it and its order in that
  example. A new spec file reorders the seeded run but changes no match; it only adds classes,
  which the spec reports until `rake golden` records them.
- **Re-recording:** `rake golden`, only for an intended change to the generated code or for
  new classes, listed in its commit.
- **Why:** it guards any refactoring of the compiler. The ERB templates (below) were built
  against it, and against the per-fixture golden files, one section at a time, byte for byte.
- **Per-fixture golden files** (`test/golden/*.rb`, `spec/golden_fixtures_spec.rb`): seven
  fixture schemas (flat, nested, recursive, list of scalars, list of DTOs,
  optional/default/factory, custom validators) under every `mode:` x `extra:` x `keys:`
  combination, 56 readable files. `UPDATE_GOLDEN=1` rewrites them. They replace the old
  "Produces:" comments as the record of what the generator emits.

## Templates (2026-10-22)

The generated source is ERB (`lib/adornment/model/templates/*.rb.erb`, `trim_mode: "-"`),
filled from views (`Views`, plain `Data`) that the compiler builds.
- **Templates do layout only.** No `ref`, `once`, `Error.new`, `format` or message building: a
  template prints view members and calls partials. `<%- -%>` tags are indented like the code
  they control.
- **Each template is compiled once**, into a method of `Renderer` (`ERB#def_method`):
  `render_validator(v)`, `render__checks(c)`, ... They compile, and ERB loads, on the first
  class compile, not on `require` (`Renderer.instance`, under a Mutex). Ruby 4.0.5: `require`
  7.7 ms to 4.6 ms (interpreter) and 10.3 ms to 4.6 ms (YJIT); the first compile takes the
  difference, so `require` plus the first compile is unchanged.
- **One template per output shape:**
  - `source`: the header and the order of the parts;
  - `validator`: one generated validator;
  - `field`: one field;
  - `_missing`: what a missing key (or an optional nil) does;
  - `_checks`: an if/elsif chain of checks, shared by scalar fields and list items;
  - `_nested_call`: shared by nested DTO fields and DTO list items;
  - `_list_dto` and `_list_scalar`: the item loops;
  - `_custom_validators`;
  - `bindings`, `dumper`, `initializer`.
- **Indentation:** a partial inside an indented block goes through `Renderer#indent`, the
  only indentation code.
- **Views carry the logic:**
  - names, key literals, the nil test, the field comment;
  - `Check(test, record, code)` lists;
  - what a missing key does: only its shape, a symbol from a frozen table by field shape and
    `extra:`; the code of each shape is in `_missing.rb.erb`.
  A field and a list item differ only in how an error is recorded: a lambda passed to the one
  method that builds value checks.
- **Table numbering:** every `ref` has a key, the same key as `once` (`[:error, 0, :type]`,
  `[:path, 0]`, `[:class, 1]`, `[:coercer, :string]`, ...). `ref` returns a placeholder; once
  every view is built, the slots are numbered by key (the field index first, so a field's
  slots stay together), and the placeholders are replaced. The numbers do not depend on the
  order the views are built in: `spec/golden_fixtures_spec.rb` renders every fixture class
  again with its views built in shuffled orders and expects the same source (with call-order
  numbering it fails). One slot per object still: the two validators of a key style share
  one key set for `extra: :forbid`.

## Questions (answered 2026-10-21)

1. Separate gem `adornment-model`, namespace `Adornment::Model`.
2. A `Field` after compilation raises, at definition time, with a clear message.
3. A frozen string is kept as it is; a mutable one is copied (`dup.freeze`). Arrays the generated
   code built are frozen; an input array is reused only if it is already frozen, otherwise copied
   and frozen. The caller's objects are never frozen.
4. `Validates(:field)` above `def self.x(value)`, one field per validator. No cross-field
   validation for now.
5. Form-style text rules for now, kept in one frozen table per mode, so a later switch (for
   example to Pydantic's rules) swaps the table and leaves the codegen alone.

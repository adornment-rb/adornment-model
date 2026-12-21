# Review (2026-10-22)

Date: 22 October 2026. Scope: the current local Ruby gem, its DSL, generated validators, tests, migration guide and benchmarks. This repository is a validation library, so this review concerns library behavior rather than a deployed web application.

## Assessment

The core architecture is strong: declarations become a frozen intermediate representation, then specialized Ruby methods. Scalar validation avoids interpreter-style schema traversal; valid frozen strings can be reused; failure trees defer path expansion. Definition checks and code-generation safety tests are valuable foundations.

Before treating this as a reliable untrusted-input boundary, fix the four reproduced correctness problems below. Next, decide whether a successfully validated DTO must always satisfy its declared schema: factory defaults currently violate that guarantee by design. Broader DSL features should follow these decisions, rather than expand a contract with unresolved edge cases.

## Method and evidence

- Read every runtime source file and inspected declaration, coercion, recursion, default, list, randomized, allocation, safety and parity tests.
- Ran `bundle exec rspec` on Ruby 4.0.5, arm64-darwin25: **126 examples, 0 failures** (seed 24396).
- Ran small isolated Ruby probes against the actual generated validators. Results are recorded below; no application source was changed.
- Existing published performance figures are dated 21 October 2026 and describe one Ruby/platform combination. A short fresh speed-gate run is recorded separately below; short runs are smoke checks, not statistically reliable benchmark replacements.
- This is source review and local behavioral testing, not a dependency vulnerability scan, production load test, or proof that all code-generation attacks are excluded. Declarations and Ruby objects are trusted application code; ordinary decoded request values are the relevant untrusted boundary.

## Confirmed bugs

### R1 — P1: Integer-to-Float coercion accepts Infinity

Evidence: `coerce.rb:42`; generated checks in `compiler.rb:395` trust successful coercion without repeating the exact type predicate.

For a lax `Field(Float)`, validating `{"n" => 10**400}` returns a successful DTO whose `n` is `Infinity`. The field explicitly promises a finite float, but the Integer branch returns `to_f` without a finiteness check. String-to-Float coercion does perform that check. The same coercer is used for list items.

Impact: downstream calculations and encoders can receive non-finite numbers despite successful validation. This is a correctness/integrity failure; it does not imply remote code execution.

Recommendation: apply the finite-result check to every coercion branch. Add scalar/list cases for huge positive and negative Integers, and ensure `validate` returns a type Failure while `validate!` raises ValidationError.

### R2 — P2: Hash defaults satisfy absent required fields

Evidence: `compiler.rb:260` reads `input[key]` before deciding whether a key is present; `validator` accepts Hash subclasses too.

For a required Integer field, `validate(Hash.new(42))` succeeds with `n == 42`, even though the Hash has no keys. A non-nil Hash default skips the missing-key branch. It can also bypass a declared default or invoke a caller's default proc.

Impact: the documented meaning of “required” depends on the input Hash's default behavior. Ordinary JSON.parse output is unaffected, but direct Ruby callers and adapters can encounter it.

Recommendation: use a lookup that distinguishes absence independently of the Hash default, and measure its hot-path cost. Test literal defaults, default procs, optional fields, both key styles and extra-key policy. If only plain default-free Hashes are supported, enforce and document that narrower boundary.

### R3 — P2: malformed/incompatible string encodings escape as exceptions

Evidence: `coerce.rb:67` calls `.zero?` on `String#casecmp`; pattern validation uses `Regexp#match?` in `emitters.rb`.

Reproduced outcomes:

- A lax Boolean field given `"true".encode("UTF-16LE")` raises NoMethodError because `casecmp` returns nil for incompatible encodings.
- A String field with `pattern: /abc/` given `"\xFF".force_encoding("UTF-8")` raises ArgumentError.

Impact: `validate` can raise on invalid values rather than return Failure. This may become an application error when callers rely on its result contract. Strict JSON parsing often rejects malformed text earlier; the public API also accepts Ruby Hashes directly.

Recommendation: define the accepted encoding policy, handle incompatible comparisons, and convert only expected encoding/pattern failures to structured errors. Avoid rescuing arbitrary application exceptions. Add encoding cases for every text coercer, not just these two.

### R4 — P2: accepted depth settings exceed safe Ruby recursion

Evidence: `config.rb:23` accepts max_depth through 10,000; `compiler.rb:226` emits recursive Ruby calls with a numerical guard.

A self-referencing DTO with `max_depth: 10000` validating a 10,000-link Hash chain raises SystemStackError on the reviewed runtime. This contradicts the configuration documentation's “never a SystemStackError” guarantee. Existing tests prove the default 64 limit works, but do not prove the entire accepted configuration range is safe.

Recommendation: use an explicit traversal stack if large depths are a supported feature. Otherwise bound configuration conservatively, document runtime dependence, and test boundary settings. Error flattening is recursive too, so review it alongside validation. Acyclic but unusually deep class graphs also deserve a separate boot/runtime stress test; that case was not reproduced here.

## Security and trust design

### R5 — P2 design risk: factory defaults bypass all validation

Evidence: `compiler.rb:362` directly copies the factory result into the field; README explicitly says factory results are not checked.

Reproduced: `Field(Integer, gt: 0, default: -> { "bad" })` produces a successful DTO holding the String `"bad"`. The bypass applies to type, constraints, list size/items and nested DTO expectations. Factory exceptions also propagate.

This is documented behavior, not a hidden regression or direct attacker-controlled code-execution issue: factories are trusted developer code. It nevertheless weakens the key invariant consumers usually expect from a validating DTO.

Recommendation: validate factory results by default, with a clearly named opt-out only if measurements justify one. Decide whether invalid results are DefinitionError/configuration failures or ordinary ValidationErrors. Never silently coerce programmer mistakes without an explicit contract.

### Resource budgets are incomplete

Evidence: list item loops and Extra.forbid collect all failures; `max_items` is opt-in; regex matching has no local timeout policy; Coerce converts arbitrarily long numeric text and Symbol text.

The default depth limit addresses recursive depth, but not total breadth, total visited nodes, numeric digit count, string bytes or error count. A very wide input can consume considerable CPU/memory even at shallow depth. A schema's expensive regular expression may also exceed an application's validation budget; this review did not run a regex exploit or establish a vulnerable deployed endpoint.

Recommendation: introduce an optional per-validation budget (`max_errors`, total nodes/items, text bytes), short-circuit before allocating large result arrays, and document request-size limits at transport boundaries. Specify how regex timeouts are configured and reported. Prefer string enums to open-ended Symbols for external identifiers. Keep these policies explicit and measurable rather than adding arbitrary global limits.

### Logging and immutability need explicit boundaries

`Model#inspect` (`class_methods.rb:107`) prints every field value. A password/token DTO can therefore expose secrets when logged. Add field-level redaction metadata that affects inspect/to_s, while keeping serialization policy independent.

ExtraKey (`errors.rb`) retains the original unknown key; Error freezes its path array but not the key object. A mutable non-string key can change the apparent path after validation. Typical JSON string keys have different practical exposure, but arbitrary Ruby Hash keys are allowed. Normalize/copy supported key types or document the limitation.

Nested DTO instances are accepted directly, without revalidation. Ruby callers can use allocate or custom methods to manufacture invalid instances; this is a trusted-process boundary, not a defense against hostile Ruby code. Document that schemas are trusted Ruby, the gem is not a sandbox, and prebuilt DTOs must come from valid construction.

### Code-generation strengths

Field identifiers are constrained, numeric literal output is grammar-checked, nonliteral declared values live in a constant table, and generated source gets a final guard before class_eval. Safety tests include hostile printed values and defaults. Keep these protections and add future extension points through structured IR rather than interpolated callbacks/source text. No exploitable code-injection path was established in this review.

## Performance

### What looks good

The checked-in 21 October results show typed flat validation at 2.42M iterations/second in the interpreter and 5.65M under YJIT, with three allocated objects per call. Frozen-string flat validation reports one allocated object per call. Those are existing repository measurements, not newly measured production throughput. The flat/nested valid cases are close to the hand-written baseline on that machine.

Compile-once specialization, constant error records, Set-backed membership, lazy nested paths and delayed scalar-string copying all support the performance goal. Keep allocation budgets alongside speed measurements.

### Important gaps and opportunities

1. **Measure error consumption.** Failure#errors rebuilds flattened errors each time; messages, to_h, inspect, equality and exception creation may trigger additional work. A benchmark that only checks failure? understates the cost paid by an API rendering errors. Measure validation alone and validation-plus-rendering separately before choosing memoization or an iterator API.
2. **Measure output use.** Model#to_h traverses the schema and builds a Hash plus pair arrays on every call. Equality builds two hashes and hash builds another. Compile direct field serializers/comparators if profiling shows these are frequent; do not optimize them speculatively.
3. **Avoid work after a known failure.** List validation can still duplicate arrays/freeze string items, and nested DTO lists allocate an output array even when invalid. A bounded/fail-fast mode may improve hostile-input behavior, but changes diagnostics and must be explicit.
4. **Measure compile cost and retained memory.** Both key styles are generated for every class; nested graph discovery is repeated; compilation is serialized by a global Monitor. Add cold compilation, many-class boot time, generated bytes, retained memory and YJIT code-size scenarios. Use compile_all! at application boot when appropriate.
5. **Broaden benchmark evidence.** The suite now includes a 1,000-item array profile, while checked-in results and parts of BENCHMARKS.md still describe phases 1–3. Publish current array and error-rendering results. Add large enums, wide schemas, recursive input and invalid encodings.
6. **Validate advertised portability.** The gem advertises Ruby >=3.3, but this review ran only 4.0.5. Add a supported-Ruby CI matrix; declaration checks also reference RubyVM::InstructionSequence, so explicitly state engine support rather than implying every Ruby implementation works.

### Fresh performance smoke check

Command: `ROUNDS=1 TIME=0.1 WARMUP=0.1 ruby benchmarks/check_ratio.rb`.
All 20 valid-case/runtime combinations passed the repository's 0.7× plain-Ruby threshold. Observed ratios were 0.91–1.30× for the interpreter and 0.97–1.18× for YJIT. This includes both 1,000-item valid array cases. One short round is useful for catching gross regressions, but cannot substantiate a release performance claim; retain the default longer, repeated run for that purpose.

The randomized generator focuses on flat schemas and a finite input pool. It contains 10**30 but not the reproduced overflow magnitude, and does not cover the unusual encodings, Hash defaults or high depth configuration used in the probes. Broaden both generated cases and independent regression cases; agreement with a reference interpreter alone does not prove the intended contract.

## DSL design

The annotation-above-reader form preserves ordinary Ruby readers and catches many mistakes early. Keep it as the core syntax. The frozen IR is a useful seam between declaration semantics and optimized execution, although Class, Regexp and Proc references mean schema is not a portable JSON schema.

The main semantic gaps are:

- **Presence versus nullability:** optional: true combines “may be omitted” and “may be nil.” It cannot represent a required-but-nullable field or an omittable-but-non-null field without another mechanism. Separate these concepts before PATCH/update use cases arrive; retain presence information for partial updates.
- **List constraint ownership:** `Field([String], max_length: 20, max_items: 10)` applies one option to items and the other to the container. This works today but becomes ambiguous as collections grow. Consider an explicit item descriptor while retaining shorthand.
- **Contradictory constraints:** min_items > max_items is rejected, but equivalent String bounds and impossible numeric intervals are not consistently rejected at declaration time. Diagnose unsatisfiable declarations early, including exclusivity and enum intersections.
- **Transport policy:** mode belongs to each nested class, while key style follows the root input's generated method. This is documented in MIGRATION.md but surprising. Add a concise parent/child example and keep migration tests for it.
- **Strict numbers:** exact Integer/Float behavior is intentional but can surprise JSON callers: a Float field rejects JSON `1` in strict mode. Make numeric policy explicit rather than silently changing it.
- **Closed extension system:** emitter/coercer tables are internal constants. If custom types are planned, design a small typed interface that returns structured errors and preserves code-generation safety; avoid requiring users to patch compiler internals.
- **Frozen-on-first-use lifecycle:** boot compilation is good for predictable requests, but application reloaders need a documented lifecycle. Test concurrent first use and reload behavior before claiming integration support.

## Missing features and recommended order

### Before a stable release

Fix R1–R4, decide R5, add regression coverage, and update the README's status: arrays and recursive limits already exist. Document list syntax, per-item constraints, error contracts and max_depth. Add CI for supported Rubies, a packaged-gem smoke test and benchmark gates in a suitable stable environment. No CI workflow is present in the reviewed file inventory.

### Highest-value API features

- Recursive serialization of nested DTOs/lists with an explicit JSON-compatible contract; current to_h is shallow and does not provide serialize/to_json policy.
- Portable JSON Schema/OpenAPI export. Version the export representation and handle recursive references, Ruby regex portability, Symbol values and executable defaults explicitly.
- Separate missing/null/presence semantics, aliases for input/output keys, and duplicate-alias conflict rules.
- Cross-field validation and custom scalar types/coercers, with stable error codes, context and paths.
- Secret-field redaction and a documented error serialization format (JSON Pointer escaping, list indexes, metadata and localization hooks).

### Add when driven by actual consumers

Date/Time/BigDecimal types; typed maps; unions and discriminated unions; nested lists; reusable constrained types; composition/inheritance with deterministic override rules; immutable copy/update helpers; framework adapters and reload integration. Inheritance currently raises explicitly; lists of lists are explicitly rejected. These are product gaps, not bugs.

Legacy JSON:API relationships, output mode and serialization parity are recorded as missing in MIGRATION.md. They are migration blockers only for consumers that use those old APIs; decide whether they belong in the gem or separate adapters.

## Suggested delivery sequence

1. Correctness: fix coercion, Hash presence, encoding failures and depth limits; preserve existing allocation budgets where possible.
2. Boundary contract: factory validation, resource/error budgets, presence/nullability and redaction.
3. Release evidence: fresh array/rendering benchmarks, supported-Ruby CI, package tests and synchronized docs.
4. Adoption: recursive serialization and schema export, followed by custom validation/types and consumer-driven features.

The library's speed-focused core is promising. The immediate priority is making its successful-result and failure-result contracts dependable across boundary values; feature breadth comes after that.

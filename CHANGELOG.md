# Changelog

## 0.1.0 (2026-12-22)

The first beta release: validating data transfer objects for Ruby, declared with
adornment-core annotations and compiled into specialized Ruby methods. Pydantic v2 is the
reference for coercion, errors and JSON Schema.

- **Declaring:** `include Adornment::Model[mode:, extra:, keys:, max_depth:, frozen:, engine:,
  pattern_timeout:]` (inherited by subclasses), then `Field(type, **constraints)` above an
  `attr_reader`, and `Validates(:field)` above custom validators.
- **Types:** Integer, Float, String, Symbol, Boolean, Time, Date, `Any`, nested model classes,
  `List[T]`, `Map[K, V]` with `Key[K]`, `Optional[T]`, `AnyOf[A, B]` and `default: Unset`.
- **Constraints:** `gt ge lt le`, `min_length max_length pattern`, `in:`, `min_items max_items`,
  on fields, list items and map keys and values.
- **Validating:** `validate` (a frozen instance or a `Failure`, never raises), `validate!`,
  `new(**fields)`, `validate_json` (duplicate keys are `invalid_json`), `validate_to_h`.
- **Errors:** Pydantic v2's contract: `type`, `loc`, `msg`, `input` and `ctx` per error.
- **Serializing:** `to_h`, `to_json`, `JSONOutput.generate`.
- **Names outside Ruby:** a field's `key:`, and `Klass.cased(:camel | :snake | :pascal | :kebab)`
  for reading and writing every nested class in that casing (`to_wire`, `validate_to_wire`).
- **JSON Schema:** `Klass.json_schema(mode: :input | :output)` and `JSONSchema::Generator`.
- **TypeAdapter:** `TypeAdapter[type, **constraints]` validates one type on its own.
- **Engines:** `:codegen` (default; ERB templates compiled once per class) and `:plain` (an
  interpreter); both pass the conformance suite shipped in the gem
  (`require "adornment/model/rspec/engine_conformance"`).
- **Requirements:** Ruby >= 3.3, adornment-core ~> 0.1, json >= 2.13, erb >= 4.0.

# frozen_string_literal: true

module Adornment
  module Model
    module Engines
      module Codegen
        # What the templates print, built by the {Compiler}: names, literals and table references,
        # already resolved. A template reads a view; it never computes one.
        # @api private
        module Views
          # The whole generated source of one class.
          Source = Data.define(:mode, :extra, :keys, :validators)

          # One generated validator ({Compiler::VALIDATORS}). `depth_failure` (the table reference) only
          # for a class in a recursive cycle; `root` (the table reference) the nodes of an input that
          # is not a Hash; `keys` the key style literal its Failures record; `forbid_keys` (the
          # declared key set) only for `extra: :forbid`; `freeze_vars` are the String fields, copied
          # once the input is valid; `conversions` the lines converting fields as `to_h` does (a dump
          # validator's); `result` the expression returned: the instance, or the dumped Hash.
          Validator = Data.define(:name, :params, :depth_failure, :root, :keys, :max_depth, :trusted, :forbid_keys, :fields, :freeze_vars,
                                  :conversions, :result)

          # One field inside a validator: the comment, the read, what a missing key (or an optional
          # nil) does ({Missing}), and the value code. `forbid`: count the key as seen.
          # `errors_before`: the local holding the error count before the value checks, for custom
          # validators.
          Field = Data.define(:comment, :var, :key, :missing, :forbid, :errors_before, :checks, :nested, :list, :map, :validators)

          # What a missing key does: the shape (`:required`, `:optional`, `:optional_seen`,
          # `:optional_default`, `:optional_default_seen`), and `absent`, what the field gets instead
          # (a default, or the recorded error; nil for an optional field without a default).
          Missing = Data.define(:shape, :var, :key, :absent, :seen, :validators)

          # One check of a value: the failing condition, the error it records (an expression), and
          # its code, written after it as a comment.
          Check = Data.define(:test, :record, :code)

          # Custom validators of a field ({Validates}) or of a list item (`validate:` in `List[...]`):
          # the value's local, the error count local, whether they run only when it is unchanged
          # (`guard`; false for a given nil, which has no checks), whether a String is frozen first, the
          # table reference of the validator list, and the expression of the error recorded when one returns an error
          # (`MODEL_VALIDATORS.at(path, var)`, put under the list and the index for an item).
          CustomValidators = Data.define(:var, :errors_before, :guard, :freeze, :skip_nil, :validators, :record)

          # A value through a nested class's generated method: `klass` (the table reference), the
          # method, `depth` (`, depth + 1` between recursive classes, else empty), the error recorded on
          # failure, `item` (a list item: one line, the value kept), `guard` (Ruby input: an instance
          # passes as it is; `dump`: the class's dump method it is dumped by, as `to_h` does, or nil).
          NestedCall = Data.define(:var, :klass, :method, :depth, :record, :item, :guard, :dump)

          # A list after its Array and size checks: `copy` (Ruby input: an Array subclass is copied
          # first), then the loop over its items: DTOs (`dto`), scalars (`scalar`) or lists (`list`); or,
          # in a list of maps, one map's entries (`map`, a {Map}).
          List = Data.define(:copy, :dto, :scalar, :list, :map)
          # The locals of a list loop: the list, the new list, the index, the size and the item;
          # `validators`: the items' own ({CustomValidators}), or nil. `dump` (a dump validator's
          # loops): the result is not frozen, and a list whose items are unchanged is kept as given.
          ListDto = Data.define(:list, :out, :index, :size, :call, :validators, :nullable, :dump)
          # `coerced`: an item may be replaced by its check (a coerced value, or an `Any` item's copy),
          # and is stored when it is no longer the list's own.
          ListScalar = Data.define(:list, :out, :index, :size, :item, :checks, :freeze_copy, :coerced, :validators, :dump)
          # Items that are lists: each item's Array and size checks, then its own loop (`inner`, a
          # {List}).
          ListList = Data.define(:list, :out, :index, :size, :item, :checks, :copy, :inner, :validators, :dump)

          # A map after its Hash and entry-count checks: its keys and values (`keys`, `values`, read with
          # Hash's own methods), the new Hash (`out`), whether it differs from the input (`changed`), the
          # index and size, and per entry the key (`key`, as converted; `given`, as the input gave it),
          # its checks, its validators and the duplicate error (`duplicate`), then the value (`var`) and
          # its code (`value`, a {Value}) and validators. `dump`: the new Hash, never frozen. `read_key`:
          # a casing's keys are read into snake_case before their checks.
          Map = Data.define(:map, :keys, :values, :out, :changed, :index, :size, :key, :given, :var, :errors_before, :key_checks,
                            :key_validators, :duplicate, :value, :value_validators, :dump, :read_key)
          # A map value's code: `checks` (a nil check first when it may be nil), then a list's or a map's
          # loop (`list`, a {List}; `map`, a {Map}), or the frozen copy of a String (`freeze`); or a nested
          # class's call (`nested`, skipped for nil when `nullable`).
          Value = Data.define(:var, :checks, :nested, :nullable, :list, :map, :freeze)
        end
      end
    end
  end
end

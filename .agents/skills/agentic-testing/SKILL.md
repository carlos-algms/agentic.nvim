---
name: agentic-testing
description: >
  mini.test TDD red/green loop and revert check. Use before creating, editing, or
  reviewing tests, and before TDD behavior changes.
---

# Agentic Testing

Read `tests/AGENTS.md`, if not yet, first for rules. This skill holds the procedure and routes
to detail.

## Tripwires

- `describe()` and `it()` names are the invariant documentation: state the
  regression the test prevents, never the method under test.
- Never assert inside deferred callbacks. mini.test runs each `it()` inside
  `pcall`; `tests/helpers/deferred_guard.lua` catches helper assertions queued
  by `vim.schedule` or `vim.defer_fn` during a case, but `vim.uv` timers,
  coroutines, bare Lua `assert`, and callbacks firing after the last case can
  still vanish. Store values and assert in the `it()` body; stub scheduling or
  use a child Neovim (`references/async-tests.md`).
- Every new or changed assertion must be able to fail. Undo the fix and confirm
  red before trusting green.
- Keep the runner's case count intact when refactoring tests: compare `Total
number of cases` before and after so no case silently disappears.
- The helpers are repo-local, not luassert or Busted. Read the signature
  contract below and `tests/helpers/assert.lua` / `tests/helpers/spy.lua`; do
  not call uncatalogued APIs from memory.

## TDD procedure

For every bug fix or behavioral change:

1. Bootstrap missing symbols so the test loads.
2. Write the failing assertion inside a `describe()` block named after the
   invariant it protects.
3. Run `make test-file FILE=<path>` and confirm a behavior failure: a wrong
   value, state, or output. A missing module, nil method, syntax error, or import
   error is setup; fix it and rerun.
4. Implement the minimum code to pass.
5. Fix and re-run `make test-file FILE=<path>` until green.
6. Run the revert check: undo the fix, keep the test, run
   `make test-file FILE=<path>`, confirm red, restore the fix. A test that stays
   green with the fix undone does not discriminate; rewrite it (see
   `references/normal-tests.md`). For a test that only enforces a type check, do
   the revert check under `make luals`.

Use `make test-file FILE=<path>` for the whole loop. It runs one file in seconds.

## Helper API contract

Read `tests/helpers/assert.lua` and `tests/helpers/spy.lua` before use. The
source is the API reference. Do not use luassert or Busted APIs from memory.

Common assertions:

- `assert.equal(actual, expected)`
- `assert.same(actual, expected)`
- `assert.are.equal(actual, expected)`
- `assert.are.same(actual, expected)`
- `assert.are_not.equal(actual, expected)`
- `assert.is_not.equal(actual, expected)`
- `assert.is_nil(value)`
- `assert.is_not_nil(value)`
- `assert.is_true(value)`
- `assert.is_false(value)`
- `assert.is_table(value)`
- `assert.truthy(value)`
- `assert.is_falsy(value)`
- `assert.has_no_errors(function() ... end)`
- `assert.spy(spy).was.called(count)`
- `assert.spy(spy).was.called_with(...)`

`assert.equal` and `assert.same` share one equality helper. `assert.spy` and
`assert.stub` wrap spies and stubs with `was.called(n)` (no argument means at
least one call) and `was.called_with(...)`.

Spy and stub traps:

- `called_with(fn)` cannot match a distinct closure: functions compare by `==`
  inside `vim.deep_equal`; pass the same function reference or inspect
  `calls[n]` manually
- Calls record `{ arg1, arg2, ..., n = arg_count }`; method calls with `:`
  include `self` first
- On stubs, `returns()` and `invokes()` share one slot; the last call wins
- `reset()` clears calls and `call_count`, not behavior

Always revert stubs and spies in `after_each`. See `references/normal-tests.md`.

## Load references only when needed

- `references/normal-tests.md`: fail/revert check, stubs, cleanup, isolation
- `references/async-tests.md`: scheduled and deferred code rules and traps
- `references/child-nvim.md`: child process tests and RPC helpers

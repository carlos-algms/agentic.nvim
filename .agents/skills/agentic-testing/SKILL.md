---
name: agentic-testing
description: >
  mini.test TDD loop, revert check, async assertion traps, and helper/cleanup
  rules. Use before creating, editing, reviewing, or debugging any test, and
  before TDD behavior changes; skipped rules hide failed assertions in deferred
  callbacks and leak process-wide state.
---

# Agentic Testing

Read `tests/AGENTS.md` first if it is not already in context; it holds the rules.
This skill holds the procedure and routes to detail.

## Tripwires

- New or edited `describe()` groups name the invariant or behavior they protect;
  new or edited `it()` names state the outcome and condition, not `should` or the
  method under test. Rename or split a legacy group you touch when its name names
  a method or no longer covers its cases.
- Never assert inside deferred callbacks. mini.test runs each `it()` inside
  `pcall`; `tests/helpers/deferred_guard.lua` catches helper assertions queued
  by `vim.schedule` or `vim.defer_fn` during a case, but `vim.uv` timers,
  coroutines, bare Lua `assert`, and callbacks firing after the last case can
  still vanish. Store values and assert in the `it()` body; stub scheduling or
  use a child Neovim (`references/async-tests.md`).
- Every new or changed assertion must be able to fail. Undo the fix and confirm
  red before trusting green.
- Keep the runner's case count intact when refactoring tests: compare
  `Total number of cases` before and after so no case silently disappears.
- Helpers are repo-local, not luassert or Busted. Read
  `references/assert-spy.md` before calling them; never call uncatalogued helper
  APIs from memory.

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

## Helpers

Use `tests/helpers/assert.lua`, `tests/helpers/spy.lua`, and
`tests/helpers/child.lua`; never call luassert or Busted APIs from memory. Read
`references/assert-spy.md` for the assertion and spy/stub contract, including
the `expect.error` fallback, equality label behavior, and spy constructor traps.
Always revert stubs and spies in `after_each`.

## Load references only when needed

- `references/assert-spy.md`: assertion and spy/stub API, `expect.error`, traps
- `references/normal-tests.md`: fail/revert check, stubs, cleanup, isolation
- `references/async-tests.md`: scheduled and deferred code rules and traps
- `references/child-nvim.md`: child process tests and RPC helpers

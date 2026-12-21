---
name: agentic-testing
description: >
  mini.test red/green loop and revert check. Use before creating, editing, or
  reviewing tests, and before TDD behavior changes.
---

# Agentic Testing

Read `tests/AGENTS.md` first for rules. This skill holds the procedure and routes
to detail.

## TDD procedure

For every bug fix or behavioral change:

1. Bootstrap missing symbols so the test loads.
2. Write the failing assertion inside a `describe()` block that states the
   invariant and why it exists.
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

## Load references only when needed

- `references/normal-tests.md`: fail/revert check, stubs, cleanup, isolation
- `references/async-tests.md`: scheduled and deferred code rules and traps
- `references/child-nvim.md`: child process tests and RPC helpers
- `references/assert-spy.md`: helper API source pointers and revert rule

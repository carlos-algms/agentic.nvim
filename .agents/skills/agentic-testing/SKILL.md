---
name: agentic-testing
description: >
  mini.test red/green loop, revert check, and which test references to load. Use
  before creating, editing, or reviewing tests, and before TDD behavior changes.
---

# Agentic Testing

The rules are in `tests/AGENTS.md`. Read it first. This skill holds the
procedure and routes to the detail references.

## TDD procedure

For every bug fix or behavioral change:

1. Bootstrap missing symbols first so the test loads.
2. Write the failing assertion.
3. Run `make test-file FILE=<path>` and confirm it fails for behavior, not
   setup:
   1. wrong: missing module, nil method, syntax error, unresolved import
   2. right: value/state/output mismatch
4. Implement the minimum code to pass.
5. Fix and re-run `make test-file FILE=<path>` until green.
6. Revert check: undo the fix (keep the test), run
   `make test-file FILE=<path>`, and confirm red. Restore the fix. Still green
   with the fix undone = the test does not discriminate; rewrite it (see
   `references/normal-tests.md`). A test that exists only to force a type check
   goes red under `make luals`, not `make test-file`; run the revert check
   there.

Use `make test-file FILE=<path>` for the whole loop. It runs one file in
seconds.

## Load references only when needed

- `references/normal-tests.md`: normal test rules, fail/revert check, stubs,
  cleanup, isolation
- `references/async-tests.md`: scheduled and deferred code rules and traps
- `references/child-nvim.md`: child process tests and RPC helpers
- `references/assert-spy.md`: where to read the helper APIs; revert rule

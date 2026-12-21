# Tests

Read this before writing or changing any test, in any folder. Most tests live
next to their module as `lua/**/<module>.test.lua`; integration tests live in
`tests/integration/`.

Procedure: skill `agentic-testing`. Detail: references `normal-tests.md`,
`async-tests.md`, and `child-nvim.md` under skill `agentic-testing`.

## Framework

Tests run on mini.test with Busted emulation (`describe`, `it`, `before_each`,
`after_each`). Do not use luassert or Busted APIs from memory. Read the helper
source before calling it: `tests/helpers/assert.lua`, `tests/helpers/spy.lua`,
`tests/helpers/child.lua`. Do not duplicate helper APIs in docs.

Group related tests under `describe()` blocks that state the invariant and why
it exists. The test file is the source of truth; docs must not cite test names.

## TDD is mandatory

Start every bug fix and behavior change with a failing test. Pure refactors,
formatting, and docs are exempt; say so in the PR.

Red must come from behavior: a wrong value, state, or output. A missing module,
nil method, syntax error, or import error is setup, not red. Fix setup and run
again.

## A test must be able to fail

A test that passes for both fixed and broken code proves nothing. For each new or
changed assertion, name the value that would make it fail. After green, revert
the fix, confirm red, then restore the fix.

Assert the observable effect, not the deepest internal you can reach. A guard
test must show WHICH guard fired. Full rules: skill `agentic-testing`,
reference `references/normal-tests.md`.

## Async tests

Never assert inside a `vim.schedule`, `vim.defer_fn`, timer, or coroutine
callback: the failure is lost. Store the value and assert in the `it()` body.
Make deferred work run before the assertion with an inline `vim.schedule` stub
or a child Neovim. Full rules and traps: skill `agentic-testing`, references
`references/async-tests.md` and `references/child-nvim.md`.

## Cleanup and isolation

- Revert every stub and spy before assertions or in `after_each`
- Never discard a `pcall` result in a test
- Teardown compares handle sets, not counts; clean up all created buffers,
  windows, tabpages, autocommands, globals, stubs, and spies
- Stub `agentic.acp.acp_transport` or anything else that opens a subprocess or
  network call in ACP and transport tests; use
  `tests/mocks/acp_transport_mock.lua`
- Tests share one Neovim process unless one uses `tests.helpers.child`
- CI is Linux-only. Do not add Windows guards. `/bin/sh`, `kill -0`, and POSIX
  process-group behavior are intentional

Full rules: skill `agentic-testing`, reference `references/normal-tests.md`.

## Commands

```bash
make test-file FILE=<path>
```

Use `make test-file` for the red/green loop. It runs one file in seconds.

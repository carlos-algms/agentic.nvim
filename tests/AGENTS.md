# Tests

Read this before writing or changing any test, in any folder. Most tests live
next to their module as `lua/**/<module>.test.lua`; integration tests live in
`tests/integration/`.

Procedure: skill `agentic-testing`. Detail: references `assert-spy.md`,
`normal-tests.md`, `async-tests.md`, and `child-nvim.md` under skill
`agentic-testing`.

## Framework

Tests run on mini.test with Busted emulation (`describe`, `it`, `before_each`,
`after_each`). Do not use luassert or Busted APIs from memory. Read the helper
source before calling it: `tests/helpers/assert.lua`, `tests/helpers/spy.lua`,
`tests/helpers/child.lua`. The helper contract lives in skill `agentic-testing`,
reference `references/assert-spy.md`; do not duplicate helper internals in docs.

Name new or edited `describe()` groups after the invariant or behavior they
protect; name new or edited `it()` cases after the outcome and condition, not
`should` or the method under test. Rename or split a group you touch when its
name names a method or no longer covers its tests. The test file is the source
of truth; docs must not cite test names.

## TDD is mandatory

Start every bug fix and behavior change with a failing test. Pure refactors,
formatting, and docs are exempt; say so in the PR.

Red must come from behavior: a wrong value, state, or output. A missing module,
nil method, syntax error, or import error is setup, not red. Fix setup and run
again.

## A test must be able to fail

Every new or changed assertion must fail without the fix. Revert the fix, confirm
red, restore it. Full rules and traps: skill `agentic-testing`, reference
`references/normal-tests.md`.

## Async tests

Never assert inside a `vim.schedule`, `vim.defer_fn`, timer, or coroutine
callback; store the value and assert in the `it()` body. Full rules and traps:
skill `agentic-testing`, references `references/async-tests.md` and
`references/child-nvim.md`.

## Cleanup and isolation

Revert every stub and spy in `after_each`, assert every `pcall` result, and
clean up every created handle. Stub subprocess or network calls in ACP and
transport tests. Tests share one Neovim process unless they use
`tests.helpers.child`. CI is Linux-only. Full rules: skill `agentic-testing`,
reference `references/normal-tests.md`.

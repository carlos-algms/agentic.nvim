# Normal test rules

Detail behind `tests/AGENTS.md`. Read before writing or changing tests.

## A test must be able to fail

A test that passes for both the fixed and the broken code proves nothing. More
than half of all CodeRabbit findings in this repo were tests of this kind.

For each new or changed assertion, name the value that would make it fail. If
no reachable value fails it, the assertion is decoration.

Green is not done. After the test passes, revert the fix, run the test, and see
it fail. Then restore the fix. A test that stays green with the fix reverted
must be rewritten.

Assert the observable effect, not the deepest internal you can reach. If both
the correct branch and the broken branch write the same private field, an
assertion on that field passes for both, and the revert check above cannot
catch it. Assert what differs: the rendered buffer, the called callback, the
window that opened.

A test that checks a guard must also show WHICH guard fired. Assert the
precondition, not only the outcome. Example: `-1` can mean "hidden" or
"destroyed"; a test that only checks `-1` passes when the wrong guard fires.

## Stubs and cleanup

Revert every stub and spy before the test's assertions, or in `after_each`. A
revert placed after an assertion never runs when that assertion fails, and the
stub leaks into every later test in the same process. Prefer `after_each`.

Never discard a `pcall` result in a test. `pcall(fn)` with the result ignored
swallows the exact failure the test exists to catch. Bind it and assert on it.

Teardown compares handle sets, never counts. Capture the baseline handles
(tabpages, windows, buffers) in `before_each`. In `after_each`, close only the
handles that are not in the baseline. A count-based loop that closes the
current tabpage can close a baseline tabpage and leave the test's own tabpage
open.

When you fix a leak in one test case, grep the whole file for the same
acquisition pattern first. If several cases share it, move the cleanup into a
shared `before_each` / `after_each` instead of fixing one case.

Clean up everything a test creates: buffers, windows, tabpages, autocommands,
globals, stubs, and spies.

## Isolation

- ACP and transport tests must stub `agentic.acp.acp_transport`, or anything
  else that opens a subprocess or a network call. Use
  `tests/mocks/acp_transport_mock.lua`. `deliver(message)` delivers by direct
  call. `deliver(message, "fast_event")` delivers from a `vim.uv` timer, in a
  fast event context; run that in a child Neovim
- All tests run in one Neovim process, in sequence, unless you use
  `tests.helpers.child`. State left by one test is seen by the next
- CI is Linux-only. Do not add Windows guards. `/bin/sh`, `kill -0`, and POSIX
  process-group behavior are intentional

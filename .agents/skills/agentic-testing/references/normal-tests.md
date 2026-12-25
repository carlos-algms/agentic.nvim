# Normal test rules

Read before writing or changing tests.

## A test must be able to fail

For each new or changed assertion, name the value that would make it fail. If no
reachable value fails it, the assertion is decoration.

After the test passes, revert the fix, run the test, and see it fail. Restore
the fix. Rewrite any test that stays green with the fix reverted.

Assert the observable effect, not the deepest internal you can reach. If the
correct and broken branches write the same private field, an assertion on that
field passes for both. Assert what differs: the rendered buffer, the called
callback, the window that opened.

A guard test must show which guard fired. Assert the precondition, not only the
outcome: `-1` can mean "hidden" or "destroyed", and checking only `-1` passes
when the wrong guard fires.

## Stubs and cleanup

Revert every stub and spy before the test's assertions, or in `after_each`.
Reverting after an assertion never runs when the assertion fails and leaks the
stub into later tests. Prefer `after_each`.

Never ignore a `pcall` result in a test. Binding and asserting it catches the
failure the test exists to catch. Teardown is not exempt: do not wrap each
cleanup call in a bare `pcall`. Collect failures, finish cleanup and restore
config, then assert once:

```lua
local cleanup_errors = {}
local ok, err = pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
if not ok then
    cleanup_errors[#cleanup_errors + 1] = tostring(err)
end
-- ...remaining cleanup and restore config...
assert.same({}, cleanup_errors)
```

Teardown compares handle sets, never counts. Capture baseline handles (tabpages,
windows, buffers) in `before_each`. In `after_each`, close only handles not in
the baseline. A count-based loop can close a baseline tabpage and leave the
test's tabpage open.

When fixing a leak in one case, grep the whole file for the same acquisition
pattern. Move shared cleanup into `before_each` / `after_each`.

Clean up every buffer, window, tabpage, autocommand, global, stub, and spy a
test creates.

## Isolation

- Stub `agentic.acp.acp_transport` or anything else that opens a subprocess or
  network call in ACP and transport tests. Use
  `tests/mocks/acp_transport_mock.lua`. `deliver(message)` delivers by direct
  call. `deliver(message, "fast_event")` delivers from a `vim.uv` timer in a
  fast event context; run that in a child Neovim
- All tests share one Neovim process unless one uses `tests.helpers.child`;
  state left by one test is seen by the next
- CI is Linux-only. Do not add Windows guards. `/bin/sh`, `kill -0`, and POSIX
  process-group behavior are intentional

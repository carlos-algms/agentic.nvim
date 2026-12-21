# Async test rules

Detail behind `tests/AGENTS.md`. Read before writing or changing async tests.

## Never assert inside a deferred callback

mini.test runs each `it()` body inside `pcall`. A callback passed to
`vim.schedule`, `vim.defer_fn`, a `vim.uv` timer, or a coroutine runs AFTER that
`pcall` has returned. An assertion that fails there is not reported, and the
test shows green.

Store the value in the callback. Assert after the callback has run, in the
`it()` body.

A test of async code must make the deferred work run before the `it()` body
asserts. Two ways, pick the first that fits:

- The test only needs the callback to have run: stub `vim.schedule` to run
  inline, `spy.stub(vim, "schedule"):invokes(function(fn) fn() end)`, and revert
  it in `after_each`. Example: `lua/agentic/utils/hooks.test.lua`
- The test needs a real event loop, a `vim.uv` timer, `vim.defer_fn` timing, or
  a fast event context: run the code in a child Neovim (`tests.helpers.child`)

Never rely on same-process scheduling without a stub: the scheduled work may not
run before the assertion, and the test passes falsely. Exempt: tests of the
test harness itself (`tests/unit/test_deferred_guard.lua`), which must run the
real `vim.schedule`.

Two checks enforce this. At runtime, every `MiniTest.expect` call, and so every
`tests.helpers.assert` call, fails the run when it runs inside a callback
queued by `vim.schedule` or `vim.defer_fn` during a test, or queued by such a
callback (`tests/helpers/deferred_guard.lua`). Regressions in
`tests/unit/test_deferred_guard.lua`:
`::"fails the run when an assertion runs in a deferred callback"`,
`::"fails the run when MiniTest.expect runs in a deferred callback"` and
`::"fails the run when a deferred callback queues an assertion"`. Statically,
`make rules` flags `assert.`, `assert(` and `expect.` inside a
`vim.schedule(function` or `vim.defer_fn(function` block.

Still on you, neither check sees them: a bare Lua `assert(...)` in a callback
the static scan misses, a `vim.uv` timer callback, and a `vim.defer_fn`
callback that fires after the last test finished.

```lua
-- Bad: the failure is silently lost
it("updates the title", function()
    vim.schedule(function()
        assert.equal(widget.title, "new")
    end)
end)

-- Good: run in a child Neovim, flush, then assert in the it() body
it("updates the title", function()
    child.lua([[ require("x").update_title_async("new") ]])
    child.flush()
    assert.equal(child.lua_get([[ require("x").title ]]), "new")
end)
```

Same-process traps:

- `vim.uv.sleep()` does not run scheduled callbacks
- `assert.has_no_errors` cannot see an error raised later, in a deferred
  callback or across child RPC
- `vim.wait()` runs scheduled callbacks, but the test still runs in the same
  process. Use a synchronous stub or a child Neovim instead

More patterns: `references/child-nvim.md`.

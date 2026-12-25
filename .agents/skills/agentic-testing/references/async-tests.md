# Async test rules

Read before writing or changing async tests.

## Never assert inside a deferred callback

mini.test runs each `it()` body inside `pcall`. A callback passed to
`vim.schedule`, `vim.defer_fn`, a `vim.uv` timer, or a coroutine runs after that
`pcall` returns. Helper assertions in `vim.schedule` or `vim.defer_fn`
callbacks queued during a case fail the run through
`tests/helpers/deferred_guard.lua`; bare Lua `assert`, `vim.uv` timer callbacks,
coroutines, and `vim.defer_fn` callbacks firing after the last case can still
fail silently and show green.

Store the value in the callback, then assert in the `it()` body after the
callback has run.

Make deferred work run before the assertion. Pick the first that fits:

- The test only needs the callback to have run: stub `vim.schedule` to run
  inline with `spy.stub(vim, "schedule"):invokes(function(fn) fn() end)`, then
  revert it in `after_each`
- The test needs a real event loop, a `vim.uv` timer, `vim.defer_fn` timing,
  or a fast event context: run the code in a child Neovim
  (`tests.helpers.child`)

Never rely on same-process scheduling without a stub: scheduled work may not run
before the assertion and the test passes falsely. Exempt tests of the test
harness, which must exercise the real `vim.schedule`.

Two checks enforce this. At runtime, every `MiniTest.expect` call and every
`tests.helpers.assert` call fails the run when run inside a callback queued by
`vim.schedule` or `vim.defer_fn`, or queued by such a callback
(`tests/helpers/deferred_guard.lua`). Statically, `make rules` flags `assert.`,
`assert(` and `expect.` inside a `vim.schedule(function` or
`vim.defer_fn(function` block.

Neither check catches: bare Lua `assert(...)` in a callback the static scan
misses, a `vim.uv` timer callback, or a `vim.defer_fn` callback that fires after
the last test finished.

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

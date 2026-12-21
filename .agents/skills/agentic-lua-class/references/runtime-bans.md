# Runtime bans

Reasons for the one-line bans in root `AGENTS.md`. Keep both lists in sync.

- **FORBIDDEN: `vim.notify`** -> use `Logger.notify`. Direct calls raise
  fast-context errors when fired from libuv callbacks or `vim.schedule`
  boundaries.
- **FORBIDDEN: calling any `nvim_*` API from a libuv callback** -> wrap it in
  `vim.schedule` and resolve live values inside the schedule. Neovim rejects
  most of its API in a fast event context:
  `E5560: nvim_win_is_valid must not be called in a fast event context`. Applies
  to every libuv entry point (stdio readers, `vim.uv` timers, `on_exit`) and
  transitively to functions they call.
  - **A deferred consumer does not make the producer safe.** `Hooks.invoke`
    dispatches through `vim.schedule`, but the caller evaluates payload fields
    before that defer. Table construction is safe in a fast event; resolving
    editor state is not. Cross to the main loop first, then resolve live values
    and build the payload inside the scheduled callback.
  - Use `vim.in_fast_event()` to branch.
- **FORBIDDEN: `goto` / `::label::`** -> Selene cannot parse it. Use inverted
  conditions or `elseif` chains.

  ```lua
  -- Bad: Uses goto (Selene parse error)
  for _, item in ipairs(items) do
      if should_skip(item) then
          goto continue
      end
      -- ... process item ...
      ::continue::
  end

  -- Good: Inverted condition
  for _, item in ipairs(items) do
      if not should_skip(item) then
          -- ... process item ...
      end
  end
  ```

- **FORBIDDEN: module-level mutable state for per-session data** -> store it on
  the owning instance. Module-level state leaks one session's state into
  another. Module-level constants are fine, as are module-level namespace ids
  (namespaces are global, extmarks are buffer-scoped), `WidgetRegistry`'s
  `bufnr -> widget` map (buffer numbers are global), and global highlight groups
  in `lua/agentic/theme.lua`.
- **FORBIDDEN: global keymaps, and direct `vim.keymap.set`/`vim.keymap.del` with
  `{ buffer = bufnr }`** -> use `BufHelpers.keymap_set` /
  `BufHelpers.keymap_del`. They pick the right option name per version: `buffer`
  was renamed to `buf` in `neovim#38360`, shipped in 0.12.0 final and removed in
  0.15. The helpers gate on `nvim-0.12.1`, so 0.12.0-dev nightlies built before
  the rename still work.
- **FORBIDDEN: `vim.api.nvim_list_wins()` to enumerate a widget's windows** ->
  enumerate through the widget's own tabpage,
  `vim.api.nvim_tabpage_list_wins(self:get_visible_tab_id())`, returning early
  when `get_visible_tab_id()` is `nil`. A hidden widget sits in no tabpage. A
  global enumeration reaches other sessions' windows and crosses tab boundaries.
- **FORBIDDEN: `vim.fn.bufwinid`** -> use `BufHelpers.find_visible_win`.
  `bufwinid` "Only deals with the current tabpage" (`$VIMRUNTIME/doc/vimfn.txt`),
  so it misses a session visible elsewhere and returns the hidden chat float.
  The helper filters non-focusable and `hide` windows and takes an optional
  tabpage.
- **FORBIDDEN: `nvim_win_set_width` / `nvim_win_set_height`** -> use
  `BufHelpers.win_set_width` / `BufHelpers.win_set_height`. Both are deprecated
  on nightly for `nvim_win_resize` (0.13+ only), and CI runs a nightly matrix, so
  the call needs the helper's version gate.
- **FORBIDDEN: bare `nvim_win_is_valid` on a handle held across an event
  boundary** -> use `BufHelpers.is_win_usable`. On 0.11.x `tabclose` leaves
  handles that answer valid but segfault in `nvim_win_close`; the helper also
  requires a live tabpage. Bare validity is fine for reads.
- **FORBIDDEN: `:set`-style writes for window-local options** -> use
  `vim.wo[winid][0].opt = val`, never `vim.wo[winid].opt = val` or
  `nvim_set_option_value(opt, val, { win = winid })`. `[0]` is the `:setlocal`
  sentinel; without it, window-local options leak to buffers that later cohabit
  the window (see `:h local-options`, `:h vim.wo`).
  - Applies to all `vim.wo` writes, not just panels. No `vim.bo` equivalent is
    needed: buffer options have no per-window memory.
  - Reads (`local x = vim.wo[winid].opt`) are unaffected; `[0]` is write-only.
- **AVOID: `nvim_set_option_value` / `nvim_get_option_value`** for buffer or
  window options when an idiomatic accessor exists. Use `vim.bo[bufnr].opt` for
  buffer options and `vim.wo[winid][0].opt` for window options. Reserve the
  `nvim_*_option_value` API for dynamic option names or non-default scopes (for
  example `scope = "global"`).
- **FORBIDDEN: unbounded `nvim --headless`** -> prefix shell commands with
  `timeout`, or use the `timeout` option of `vim.system`. A failing `-c`
  command never reaches `qa!`, and the process hangs.

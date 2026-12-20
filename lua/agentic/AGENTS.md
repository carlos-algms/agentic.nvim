# Runtime rules for `lua/agentic/`

Applies to every file under `lua/agentic/`. Folder rules add to these:
`ui/AGENTS.md`, `acp/AGENTS.md`, `utils/AGENTS.md`.

## Ownership is keyed by session

Ownership is keyed by **session**, never by tabpage. `SessionRegistry` maps an
integer session key to a `SessionManager`; placement derives live from
`ChatWidget:get_visible_tab_id()`, and nothing stores a tabpage handle. A session
can be visible in any tabpage, or in none, and keeps generating while hidden.
See ADR 0008.

`AgentInstance` owns one shared ACP subprocess per provider. Each
`SessionManager` owns one ACP session id on that shared client. See ADR 0004.
`SessionManager`'s `@class` fields list everything a session owns.

`SessionRegistry.show_session` is the only path that SWITCHES a session between
tabpages; it enforces the ADR 0008 invariants. `ChatWidget:show` is also called
in place by `rerender`, `rotate_layout` and the clipboard paste handler — ADR
0008 lists why each cannot move a widget. A fourth caller needs the same proof.

Two consequences bite every runtime change:

- **A session may have no window.** `get_visible_tab_id()` returns `nil` for a
  background session. Nil-check and degrade; never assume a window exists.
- **Liveness cannot be captured across an async boundary.** A scheduled callback
  can outlive the session that queued it. Check `SessionManager._destroyed` and
  re-resolve subscribers and windows _inside_ the callback, not at schedule time.

## Resolving a session

Four entry points on `SessionRegistry`. Only one creates. Pick in this order:

1. You hold a known session key -> `get(session_key)`. Exact registered session,
   else `nil`. Never creates, and changes neither placement nor recency.
   Regressions:
   `lua/agentic/session_registry.test.lua::"returns the registered session without changing recency or placement"`
   and `::"returns nil for an unknown key without creating a session"`.
2. The command should open a chat, creating one if needed -> `resolve_or_create()`.
   With `settings.new_session_per_tab`, use the visible or remembered chat for this tab.
   With the setting disabled, use `current()`.
   Creation starts work on a provider subprocess.
   Regression:
   `tests/integration/test_multi_session.lua::"reopens the current tab's hidden chat after using another tab"`.
3. The action must stay in the current tabpage -> `visible_here()`. Session
   visible in the current tabpage, else `nil`.
4. Otherwise -> `current()`. `visible_here()`, falling back to the registered
   most-recent session. Never creates. **This is the default choice.**

Worked examples:

- `Agentic.close`, `Agentic.rotate_layout`, and `Agentic.destroy_session()` without a key use `visible_here()`.
  The `new_session()` keep-or-destroy prompt also stays in the current tab and can use its remembered chat.
  Using global recency in either destructive path lets an empty tab destroy another tab's chat.
  Regressions:
  `tests/integration/test_multi_session.lua::"does not destroy another tab's chat from an empty tab"`
  and `::"starts a new session in an empty tab without asking to destroy another"`.
- `SessionRegistry.show_session` must check for a failed startup before changing windows.
  The creation-response hook can navigate while deferred failure cleanup still holds the failed chat in the registry.
  Regression:
  `tests/integration/test_multi_session.lua::"keeps the visible chat when a failure hook navigates to a failed chat"`.
- `SessionNavigation.next` and `SessionNavigation.previous` use `current()` as the starting point for global navigation.
- Clipboard paste closure — resolves a widget through `WidgetRegistry`, then
  uses `get(session_key)`. Runs on every `vim.paste` and must not create
  anything. Regression:
  `lua/agentic/agentic.test.lua::"does not create a session from clipboard callbacks"`.

All four return `SessionManager|nil`, `resolve_or_create` included:
`SessionRegistry.create` returns `nil` when
`ACPHealth.check_configured_provider()` fails, so an unconfigured user gets `nil`
from the creating entry point too. Nil-check every bare return.

`resolve_or_create(callback)` takes an optional callback, invoked with the
session selected under `settings.new_session_per_tab`. It is `pcall`ed: a callback error is reported through
`Logger.notify` and NOT re-raised, so the caller sees a normal return. Do not
rely on an error escaping the callback to abort the caller.

## Scoped storage

Use the narrowest valid scope. Per-session state belongs on the owning instance
(`SessionManager`, `ChatWidget`, `DiffCoordinator`), not in Neovim scoped
storage.

| Scope  | Accessor         | Purpose          |
| ------ | ---------------- | ---------------- |
| Buffer | `vim.b[bufnr]`   | Custom variables |
| Buffer | `vim.bo[bufnr]`  | Built-in options |
| Window | `vim.w[winid]`   | Custom variables |
| Window | `vim.wo[winid]`  | Built-in options |
| Tab    | `vim.t[tabpage]` | Custom variables |

- `vim.b` and `vim.w` are custom variables; `vim.bo` and `vim.wo` are built-in
  options. An invalid option name in `vim.bo` / `vim.wo` throws.
- Write window-local options through `vim.wo[winid][0]` — see "Banned calls".
- Prefer buffer-local autocommands.
- `vim.t[tabpage].agentic_last_session_key` holds one session key.
  When a starting chat moves, the former tab can still reopen the chat it displaced.
  Regression:
  `tests/integration/test_multi_session.lua::"keeps a previous chat recoverable when the starting chat moves away"`.

## Logger

`Logger` only has `debug()`, `debug_to_file()`, and `notify()`. There is no
`warn()`, `error()`, or `info()`. `debug()` and `debug_to_file()` print only when
`Config.debug` is set.

## Neovim API facts

These are Neovim behaviors, not repo choices. They answer questions reviewers
ask often.

- `nvim_win_text_height(winid, opts)` returns a table, not an integer
  (`all`, `fill`, `end_row`, `end_vcol`). Read the line count from
  `result.all`, and guard with `type(result) ~= "table"`. Examples:
  `WidgetLayout`, `tool_call_fold.lua`.
- `virt_lines` chunks never wrap. Neovim truncates a virtual line wider than the
  window (`virt_lines_overflow` defaults to `"trunc"`), while a real buffer line
  wraps with `'wrap'`. Pre-wrap the text with `strdisplaywidth`, split a word
  wider than a whole row, and count the resulting rows in the window height.
  Regression:
  `lua/agentic/ui/config_options_modal.test.lua::"splits a single word wider than the modal"`.
- Assigning a table to `vim.b[...]`, `vim.w[...]`, or `vim.t[...]` stores a
  copy, not a reference. `vim.deepcopy()` is not needed when seeding them from a
  module constant, and mutating the original later does not change the stored
  value.
- `vim.fn.bufadd` / `vim.fn.bufnr` do not read the file from disk until the
  buffer is shown in a window. Creating a buffer and changing it in the same
  tick costs no I/O and shows nothing.

## Failure and partial state

- A failed call can leave partial editor state: `:diffthis` can set `'diff'`
  before raising E96. Roll back from live state (usable handles, actual option
  values), never from the call's success flag. Restore prior state, not a
  default: record whether the target was already in that mode and undo only
  what setup enabled. Regressions:
  `lua/agentic/ui/diff_split_view.test.lua::"rolls back target window diff mode when its diffthis fails"`
  and `lua/agentic/ui/diff_split_view.test.lua::"preserves an existing target diff mode during rollback"`.
- A partial merge that preserves an earlier value must preserve it only when
  present; a missing earlier value must never overwrite a later resolved one.
  Provider collection fields replace whole; never deep-merge list fields. An
  omitted field keeps the previous latest value; an explicit empty list clears
  it. Keep frozen render snapshots separate from latest provider data read by
  side effects (hooks, completion). Keep resolved latest paths separately from
  the diff list so clearing diffs without replacement paths still notifies
  every prior file; replacement paths replace that set. History records use
  latest provider data for their rendered fields so provider handoff replays
  the final state; replay itself preserves supplied latest metadata and renders
  supplied rendered fields. The first permission update for a tool call
  refreshes rendered diffs from the effective latest state so files added or
  changed by an earlier ordinary update appear in chat even when the permission
  request omits diffs; ordinary updates keep rendered diffs frozen. Regressions:
  `lua/agentic/ui/message_writer.test.lua::"refreshes rendered diffs for the first permission scope"`,
  `lua/agentic/ui/message_writer.test.lua::"refreshes permission scope from retained latest diffs when update omits them"`,
  `lua/agentic/session_manager.test.lua::"marks first permission updates for rendered scope refresh"`,
  `lua/agentic/ui/message_writer.test.lua::"keeps latest provider data when an update omits it"`,
  `::"replaces latest diffs with an explicit empty list"`,
  `::"keeps all latest paths when a clear omits paths"`,
  `::"keeps supplied latest metadata and rendered fields on replay"`,
  `::"drops replayed hook metadata when a live update reuses the id"`,
  `::"does not restore historical path after a later live update"`,
  `lua/agentic/session_manager.test.lua::"notifies all latest paths when completion clears diffs"`,
  `lua/agentic/session_manager.test.lua::"stores latest provider diffs in history for replay"`,
  and `lua/agentic/session_manager.test.lua::"prefers latest update diffs for on_file_edit"`.
- Permission previews and hooks read latest provider state, not frozen render
  data. A location-only update retargets latest diffs and paths; preserve every
  path from provider collection fields (`locations`) for hooks. Replay blocks
  must not dispatch inherited hooks, and provider handoff strips latest provider
  hook fields from copied tool calls. Replayed trackers keep rendered data for
  display but drop inherited hook metadata on the first live update reusing the
  ID, and never fall back to rendered historical diffs or paths on later
  updates. Regressions:
  `lua/agentic/ui/diff_coordinator.test.lua::"previews latest provider state instead of frozen render data"`,
  `lua/agentic/ui/message_writer.test.lua::"retargets latest paths on a location-only update"`,
  `lua/agentic/ui/message_writer.test.lua::"resolves all location paths when diffs are absent"`,
  `lua/agentic/provider_switcher.test.lua::"strips inherited hook state from copied tool calls"`,
  `lua/agentic/ui/message_writer.test.lua::"keeps supplied latest metadata and rendered fields on replay"`,
  `lua/agentic/ui/message_writer.test.lua::"drops replayed hook metadata when a live update reuses the id"`,
  and `lua/agentic/ui/message_writer.test.lua::"does not restore historical path after a later live update"`.
- Shared preview state is keyed by canonical path and owned per tool call.
  Gate every access path, not only append; compare paths after canonicalizing.
  Inline and split layout behavior must match when both implement a preview
  feature. Regressions:
  `lua/agentic/ui/diff_preview.test.lua::"rejects another tool call's first diff on a suggestion"`,
  `lua/agentic/ui/diff_preview.test.lua::"rejects an aliased-path suggestion append from another tool call"`,
  `lua/agentic/ui/diff_preview.test.lua::"rejects another tool call's first diff on an existing-file preview"`,
  `lua/agentic/ui/diff_preview.test.lua::"normalizes split path before ownership check"`,
  `lua/agentic/ui/diff_split_view.test.lua::"rejects another tool call's first diff on an existing split"`,
  `lua/agentic/ui/diff_preview.test.lua::"composes inline diffs that depend on earlier inserted text"`,
  and `lua/agentic/ui/diff_split_view.test.lua::"preserves a meaningful trailing blank line"`.
- Collection replacement depends on presence, not length: a present empty list
  emits and clears the field, while an omitted field keeps prior state. Merge
  independent provider path sources (diffs and locations) for side effects
  instead of treating one as a fallback for the other; keep per-file diff
  identities when a multi-file update carries only locations. Regressions:
  `lua/agentic/acp/acp_client.test.lua::"emits empty location paths when locations is explicitly empty"`,
  `lua/agentic/acp/acp_client.test.lua::"keeps rawInput target independent of locations"`,
  `lua/agentic/ui/message_writer.test.lua::"clears location paths when an explicit empty list replaces them"`,
  `::"preserves diff paths when an explicit empty location list clears locations"`,
  `::"keeps a retained pathless diff path when empty locations clear"`,
  `::"keeps rawInput target independent of diff and locations"`,
  `::"keeps raw target when a location update repeats the diff path"`,
  `::"preserves raw target when a diff update repeats the same target"`,
  `::"abandons raw target when a location update retargets a single-file edit"`,
  `::"abandons raw target when replacement diffs move to a new location"`,
  `lua/agentic/acp/acp_client.test.lua::"drops rawInput target when explicit diffs target another path"`,
  `lua/agentic/ui/message_writer.test.lua::"includes location paths alongside diff paths"`,
  `::"preserves per-file diff paths on a multi-file location-only update"`,
  `::"uses stored locations when retargeting a diff path"`,
  and
  `lua/agentic/ui/tool_call_diff.test.lua::"merges location paths with diff paths without duplicates"`.
- Duplicate permission requests must stop before every side effect, including
  hook dispatch: no show can overwrite the pending original's displayed path,
  no duplicate callback can clear its preview, and rejected duplicate metadata
  must not reach later hooks. Restore the pre-update provider snapshot when
  rejecting the duplicate: tracker rendered and latest diffs/file paths, raw
  target, path collections, and the chat-history record, so cancelled metadata
  cannot survive in handoff history. Permission-origin tool updates for a
  pending request are skipped before message rendering, so rejected duplicate
  diffs never paint visible rows. Permission rejection classification reads the
  chosen option's `kind`, never literal option IDs. Regressions:
  `lua/agentic/session_manager.test.lua::"rejects duplicate permission requests without touching the preview"`,
  `lua/agentic/session_manager.test.lua::"restores provider state when rejecting duplicate permission metadata"`,
  `lua/agentic/session_manager.test.lua::"skips duplicate permission updates before rendering"`,
  `lua/agentic/session_manager.test.lua::"classifies rejection by option kind, not option id"`,
  `lua/agentic/acp/acp_client.test.lua::"marks permission tool-call updates as permission-origin"`,
  and
  `lua/agentic/ui/permission_manager.test.lua::"reports pending requests by tool call id"`.
- Cleanup targets every accepted or displayed instance for a request, not the
  latest or rendered path. Retiring a preview clears its displayed record so it
  cannot be copied into accepted paths later. Failed calls release every owned
  suggestion with failure-specific discard cleanup instead of promoting it to a
  real-file view. Completion hooks are idempotent per tool call and path across
  repeated terminal updates. Hook payloads resolve
  editor state inside the scheduled callback, but entity identity is captured
  before scheduling: the edit hook captures the bound loaded buffer at
  completion and only revalidates that same handle and path binding in the
  callback. A buffer repurposed since completion, or a different buffer loaded
  later at the same path, is passed as nil. A path delivered with `bufnr = nil`
  is still recorded delivered; repeated completions do not redeliver after the
  buffer loads, so buffer-only hooks own recovery for skipped work. Session
  identity is also captured before scheduling so a late callback still has the
  completed edit's session ID. Regressions:
  `lua/agentic/ui/diff_coordinator.test.lua::"clears the displayed path after later updates retarget the preview"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"retires a split without inline fallback when composition restores original"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"retains every accepted path for completion cleanup"`,
  `lua/agentic/session_manager.test.lua::"invokes on_file_edit once per path across repeated completions"`,
  `lua/agentic/session_manager.test.lua::"cleans latest suggestion path after retargeting without a displayed preview"`,
  `lua/agentic/session_manager.test.lua::"cleans accepted suggestion path after retargeting"`,
  `lua/agentic/session_manager.test.lua::"cleans all accepted and displayed suggestion paths"`,
  `lua/agentic/session_manager.test.lua::"discards all accepted and displayed suggestion paths on failure"`,
  `lua/agentic/ui/diff_preview.test.lua::"discards only the owning suggestion without promoting it"`,
  `lua/agentic/session_manager.test.lua::"revalidates hook buffer binding when the callback runs"`,
  `lua/agentic/session_manager.test.lua::"does not resolve a buffer loaded after completion"`,
  `lua/agentic/session_manager.test.lua::"does not redeliver a path after a nil-buffer hook on repeated completion"`,
  `lua/agentic/session_manager.test.lua::"captures session identity before the queued hook runs"`,
  `lua/agentic/utils/hooks.test.lua::"resolves a data factory when the scheduled callback runs"`,
  and
  `lua/agentic/session_manager.test.lua::"stores latest provider diffs in history for replay"`.
  Hook dispatch is recorded as delivery before the scheduled callback runs; a
  failed callback owns its retry, and a repeated completion report is not an
  acknowledgment.

## Banned calls

Root `AGENTS.md` lists these in one line each. This section holds the reason and
the regression test for each one.

- **FORBIDDEN: `vim.notify`** -> use `Logger.notify`. Direct calls raise
  fast-context errors when fired from libuv callbacks or `vim.schedule`
  boundaries.
- **FORBIDDEN: calling any `nvim_*` API from a libuv callback** -> wrap it in
  `vim.schedule` and resolve live values INSIDE the schedule. Neovim rejects most
  of its API in a fast event context:
  `E5560: nvim_win_is_valid must not be called in a fast event context`. Reached
  from every libuv entry point — stdio readers, `vim.uv` timers, `on_exit`
  handlers. The rule is transitive: a function you call from the callback is in
  the fast context too.
  - **A deferred consumer does not make the producer safe.** `Hooks.invoke`
    dispatches every payload through `vim.schedule`, but the caller evaluates
    payload fields before that defer. Pure Lua table construction is safe in a
    fast event; resolving editor state is not. Cross to the main loop first, then
    resolve live values and build the payload inside the scheduled callback. A
    value captured earlier describes the world when the fast callback fired, not
    when the consumer runs — the defect corrected at `SessionManager`'s
    `on_response_complete` payload.
  - `vim.in_fast_event()` is the predicate when you genuinely need to branch.
  - Regression:
    `lua/agentic/session_manager.test.lua::"builds the create hook payload outside a fast event"`.
    It drives the callback from a `vim.uv` timer in a child Neovim. For a
    transport-level fast context, `tests/mocks/acp_transport_mock.lua`'s
    `deliver(message, "fast_event")` delivers from a `vim.uv` timer; run it in
    a child Neovim (`lua/agentic/acp/acp_client.test.lua`).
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
  the owning instance. It leaks one session's state into another. Module-level
  constants are fine. So are module-level namespace ids (namespaces are global,
  extmarks are buffer-scoped) and `WidgetRegistry`'s `bufnr -> widget` map
  (buffer numbers are global). Highlight groups are global and live in
  `lua/agentic/theme.lua`.
- **FORBIDDEN: global keymaps, and direct `vim.keymap.set`/`vim.keymap.del` with
  `{ buffer = bufnr }`** -> use `BufHelpers.keymap_set` /
  `BufHelpers.keymap_del`. They pick the right option name per version: `buffer`
  was renamed to `buf` in `neovim#38360` (shipped in 0.12.0 final, `buffer`
  removed in 0.15). The helpers gate on `nvim-0.12.1`, so 0.12.0-dev nightlies
  built before the rename — which answer `has("nvim-0.12") == 1` but reject
  `buf` — still work.
- **FORBIDDEN: `vim.api.nvim_list_wins()` to enumerate a widget's windows** ->
  enumerate through the widget's own tabpage,
  `vim.api.nvim_tabpage_list_wins(self:get_visible_tab_id())`, returning early
  when `get_visible_tab_id()` is `nil` — a hidden widget sits in no tabpage. A
  global enumeration reaches other sessions' windows. Regressions in
  `lua/agentic/ui/chat_widget.test.lua`: `::"returns nil for a hidden widget"`
  (nil-tab early return), `::"never returns another widget's window in the same tab"`
  (tabpage scoping) and `::"does not fall back to an eligible window in another tab"`
  (the cross-tab case a global enumeration silently passes).
- **FORBIDDEN: `vim.fn.bufwinid`** -> use `BufHelpers.find_visible_win`.
  `bufwinid` "Only deals with the current tabpage"
  (`$VIMRUNTIME/doc/vimfn.txt`), so it finds nothing for a session visible
  elsewhere, and it returns the hidden chat float. The helper filters
  non-focusable and `hide` windows and takes an optional tabpage. Regression:
  `lua/agentic/utils/buf_helpers.test.lua::"restricts the search to a given tabpage"`.
- **FORBIDDEN: `nvim_win_set_width` / `nvim_win_set_height`** -> use
  `BufHelpers.win_set_width` / `BufHelpers.win_set_height`. Both are deprecated
  on nightly for `nvim_win_resize` (0.13+ only), and CI runs a nightly matrix job,
  so the call needs the helper's version gate. Coverage:
  `lua/agentic/utils/buf_helpers.test.lua`.
- **FORBIDDEN: bare `nvim_win_is_valid` on a handle held across an event
  boundary** -> use `BufHelpers.is_win_usable`. On 0.11.x `tabclose` leaves
  handles that answer valid but segfault in `nvim_win_close`; the helper also
  requires a live tabpage. Bare validity stays fine for reads. Test mocks that
  model window handles follow the same rule. Regression:
  `lua/agentic/utils/buf_helpers.test.lua::"returns false for a valid window whose tabpage is gone"`.
- **FORBIDDEN: `:set`-style writes for window-local options** -> use
  `vim.wo[winid][0].opt = val`, never `vim.wo[winid].opt = val` or
  `nvim_set_option_value(opt, val, { win = winid })`. `[0]` is the `:setlocal`
  sentinel; without it, window-local options leak to buffers that later cohabit
  the window (see `:h local-options`, `:h vim.wo`).
  - Applies to ALL `vim.wo` writes, not just panels. No `vim.bo` equivalent is
    needed: buffer options have no per-window memory.
  - Reads (`local x = vim.wo[winid].opt`) are unaffected; `[0]` is write-only.
  - Regression:
    `lua/agentic/ui/buffer_guard.test.lua::"does not leak widget window options to the editor window after redirect"`.
- **AVOID: `nvim_set_option_value` / `nvim_get_option_value`** for buffer or
  window options when an idiomatic accessor exists. Use `vim.bo[bufnr].opt` for
  buffer options and `vim.wo[winid][0].opt` for window options. The
  `nvim_*_option_value` API is reserved for cases that need a dynamic option
  name or a non-default scope (e.g. `scope = "global"`).

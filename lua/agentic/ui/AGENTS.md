# UI / chat buffer

Hard rules and traps for `lua/agentic/ui/`. Read the code before changing
behavior.

Ownership: `SessionManager`'s `@class` fields list what each session owns.
`ChatWidget` owns the buffers and windows only (`buf_nrs`, `win_nrs`).
`WidgetLayout`, `BufferGuard`, and `WindowDecoration` are modules that
`ChatWidget` calls, not objects it holds.

Show/hide/destroy and fallback windows: skill `agentic-ui-widget-lifecycle`.
Chat-buffer content, tool-call blocks, permissions: skill
`agentic-ui-message-writer`.

`MessageWriter` (one per chat buffer) owns chat-buffer content. Its parts:

- `ToolCallFold`: manual folds and anchor pads. ADR 0001
- `ToolCallDiff`: diff extraction and minimization
- `ToolBlockBorder`: fence glyphs via statuscolumn. ADR 0002
- `PermissionManager`: pending permissions and focus state. Button and status
  rows are rendered by `MessageWriter`
- `DiffPreview`: existing-file previews use the real file buffer; new-file
  previews use a suggestion buffer. Neither uses the chat buffer. Regressions:
  `lua/agentic/ui/diff_preview.test.lua::"skips a second inline owner for an existing-file buffer"`
  and `lua/agentic/ui/diff_preview.test.lua::"creates suggestion buffer with real text for new files"`
- `DiffPreview` previews only the first referenced file's diffs when a tool call
  spans several files, combining same-file diffs in both layouts. Each extra
  file would open another split window pair (4 files = 8 windows), which is
  unreadable; every diff still renders in the chat block. Regressions:
  `lua/agentic/ui/diff_coordinator.test.lua::"merges same-file diffs for the first path only"`
  and `lua/agentic/ui/diff_coordinator.test.lua::"previews only the first file's diffs in split layout"`
- Rendering the current approval scope in chat is required before the first
  permission request: refresh rendered tool-call diffs from the effective latest
  state, including when the permission request omits diffs and an earlier
  ordinary update already carried the added or changed files. Ordinary
  non-permission updates keep rendered diffs frozen. Regressions:
  `lua/agentic/ui/message_writer.test.lua::"refreshes rendered diffs for the first permission scope"`,
  `lua/agentic/ui/message_writer.test.lua::"refreshes permission scope from retained latest diffs when update omits them"`,
  and
  `lua/agentic/session_manager.test.lua::"marks first permission updates for rendered scope refresh"`.
- Live previews are non-destructive on failure: a failed same-file append must
  keep the preview already shown for that file; never fall back to a path that
  clears or replaces it. A preview that keeps earlier content after an owned
  append cannot compose, in either split or inline layout, is marked incomplete
  (`split_state.incomplete` / `preview_incomplete`) and reported as a distinct
  handled outcome; callers must stop applying later hunks and keep its displayed
  path, not treat the partial preview as success. A failed owned append must not
  fall back to matching the hunk against the original source and painting it
  alone. A later successful append clears the incomplete flag. Regressions:
  `lua/agentic/ui/diff_preview.test.lua::"keeps the existing split when an appended diff fails to match"`,
  `lua/agentic/ui/diff_preview.test.lua::"marks inline preview incomplete when an append cannot compose and clears it on a later match"`,
  `lua/agentic/ui/diff_preview.test.lua::"marks a suggestion incomplete when an appended diff cannot match and clears on a later match"`,
  `lua/agentic/ui/diff_split_view.test.lua::"marks a split incomplete when an appended diff cannot match and clears it on a later match"`,
  and
  `lua/agentic/ui/diff_coordinator.test.lua::"stops and keeps the displayed path when an append is incomplete"`.
  If a first hunk fails without a composed preview, the coordinator stops
  instead of applying a later hunk alone, and a thrown hunk also stops the
  sequence while keeping any earlier preview. A harmless empty hunk returns a
  distinct no-op outcome and does not stop later hunks, but classify it only
  after consulting any composed preview: an existing nonempty target (disk file
  or loaded buffer) renders an empty replacement as a deletion preview, and an
  owned append replaces the composed preview (clearing content when empty) in
  split, inline, and suggestion paths, including repeated empty replacements of
  an already-empty owned split. Only a genuinely empty or nonexistent target is
  a no-op. Rejection cleanup deletes a buffer only when it is a suggestion
  buffer with no disk file; never delete a real loaded buffer that can hold
  unsaved work. A suggestion refresh resolves the target window before
  rewriting, keeps earlier content, and returns incomplete when no window opens.
  Regressions:
  `lua/agentic/ui/diff_preview.test.lua::"keeps an unsaved loaded buffer when rejecting a deletion preview"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"stops after a thrown hunk while keeping the earlier preview"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"continues after a harmless empty diff entry"`,
  `lua/agentic/ui/diff_preview.test.lua::"returns a no-change outcome for an empty diff"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps deletion preview for an empty replacement on an existing nonempty file"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps deletion preview for a loaded buffer with no disk file"`,
  `lua/agentic/ui/diff_preview.test.lua::"composes an empty full replacement in the split append sequence"`,
  `lua/agentic/ui/diff_preview.test.lua::"composes an empty full replacement in the inline append sequence"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"reaches the final hunk after repeated empty full replacements in split layout"`,
  `lua/agentic/ui/diff_preview.test.lua::"clears a suggestion on empty full replacement and accepts a later replacement"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"does not open a later hunk alone when the first hunk fails"`,
  `lua/agentic/ui/diff_preview.test.lua::"preserves a same-owner suggestion when refresh cannot open"`,
  and
  `lua/agentic/ui/diff_preview.test.lua::"keeps earlier suggestion content and marks incomplete when append refresh cannot open"`.
- Preview ownership is per tool call and gates every path that reads, mutates,
  or clears a shared preview buffer: first diff and append, suggestion and
  existing-file previews, split and inline, clear and suggestion cleanup. An
  ownership check on the append path alone is not enough. Compare paths after
  canonicalizing with `FileSystem.to_absolute_path`; never compare raw provider
  spellings or key a state map before normalizing it. Regressions:
  `lua/agentic/ui/diff_coordinator.test.lua::"does not append a later hunk to another tool call's split"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"does not append a later hunk to another tool call's inline preview"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"does not clear another tool call's preview on terminal cleanup"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps another tool call's new-file suggestion on append"`,
  `lua/agentic/ui/diff_preview.test.lua::"rejects another tool call's first diff on a suggestion"`,
  `lua/agentic/ui/diff_preview.test.lua::"rejects an aliased-path suggestion append from another tool call"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps another tool call's preview when clear owner differs"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps another tool call's suggestion when cleanup owner differs"`,
  and
  `lua/agentic/ui/diff_preview.test.lua::"normalizes split path before ownership check"`.
  First diffs are guarded too, in both split and inline layouts, and a foreign
  split never falls through to inline or reports itself as displayed. Reject
  duplicate permission requests before showing or clearing any preview so the
  pending original keeps its displayed path and split. Regressions:
  `lua/agentic/ui/diff_preview.test.lua::"rejects another tool call's first diff on an existing-file preview"`,
  `lua/agentic/ui/diff_split_view.test.lua::"rejects another tool call's first diff on an existing split"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"does not replace another tool call's split on first diff"`,
  `lua/agentic/session_manager.test.lua::"rejects duplicate permission requests without touching the preview"`,
  and
  `lua/agentic/ui/permission_manager.test.lua::"reports pending requests by tool call id"`.
- Track the path a preview actually displayed per tool call, and clear that
  instance when permission resolution or terminal cleanup runs, even if later
  updates retarget the latest path. Refusing another owner's preview must be
  visible and name both the owner and the requester, for inline and split
  previews. Regressions:
  `lua/agentic/ui/diff_coordinator.test.lua::"clears the displayed path after later updates retarget the preview"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"does not replace another tool call's split on first diff"`,
  `lua/agentic/ui/diff_preview.test.lua::"rejects another tool call's first diff on a suggestion"`,
  and
  `lua/agentic/ui/diff_preview.test.lua::"rejects another tool call's first diff on an existing-file preview"`.
  A suggestion buffer also carries a persistent per-tool-call owner; accepting
  it clears the active preview ID, so cleanup and replacement must check the
  stored owner, not only active preview state, on both acceptance and rejection
  paths. Accepted suggestion paths are retained as a set until terminal cleanup
  even when a later update retargets the call, while a retired preview clears
  its displayed record so it is never recorded as accepted. Cleanup without an
  accepted or displayed path falls back to the latest provider target before
  rendered diff data. Regressions:
  `lua/agentic/ui/diff_preview.test.lua::"keeps another tool call's accepted suggestion after active preview clears"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"remembers the displayed path for completion cleanup after acceptance"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"retains every accepted path for completion cleanup"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"retires a split without inline fallback when composition restores original"`,
  `lua/agentic/session_manager.test.lua::"cleans accepted suggestion path after retargeting"`,
  `lua/agentic/session_manager.test.lua::"cleans all accepted and displayed suggestion paths"`,
  `lua/agentic/session_manager.test.lua::"discards all accepted and displayed suggestion paths on failure"`,
  `lua/agentic/ui/diff_preview.test.lua::"discards only the owning suggestion without promoting it"`,
  and
  `lua/agentic/session_manager.test.lua::"cleans latest suggestion path after retargeting without a displayed preview"`.
- Permission previews and hooks read latest provider state, not the frozen
  render snapshot. A location-only update retargets latest paths and diffs
  only when the call unambiguously has one file; multi-file calls keep each
  diff's path. An explicit empty `locations` list clears location-derived
  paths, while diffs and location paths merge for hooks instead of one
  suppressing the other; retained diffs still supply their paths when an empty
  locations list clears locations. The `raw_file_path` source is independent
  of diffs and locations and survives an explicit empty locations list; only an
  actual canonical diff-path change on a single-file location retarget abandons
  the stale raw target, while repeating the same diff path preserves it. A
  replacement diff together with locations abandons raw only when the primary
  target actually changes and raw is not among the incoming targets; repeating
  the same diff target preserves raw provenance. Retarget guards read effective
  stored `file_paths`, not only the incoming payload. Regressions:
  `lua/agentic/ui/diff_coordinator.test.lua::"previews latest provider state instead of frozen render data"`,
  `lua/agentic/ui/message_writer.test.lua::"retargets latest paths on a location-only update"`,
  `::"preserves per-file diff paths on a multi-file location-only update"`,
  `::"uses stored locations when retargeting a diff path"`,
  `::"clears location paths when an explicit empty list replaces them"`,
  `::"preserves diff paths when an explicit empty location list clears locations"`,
  `::"keeps a retained pathless diff path when empty locations clear"`,
  `::"keeps rawInput target independent of diff and locations"`,
  `::"keeps raw target when a location update repeats the diff path"`,
  `::"preserves raw target when a diff update repeats the same target"`,
  `::"abandons raw target when a location update retargets a single-file edit"`,
  `::"abandons raw target when replacement diffs move to a new location"`,
  `lua/agentic/acp/acp_client.test.lua::"keeps rawInput target independent of locations"`,
  `::"includes location paths alongside diff paths"`,
  and
  `lua/agentic/ui/message_writer.test.lua::"resolves all location paths when diffs are absent"`.
- Inline and split layouts compose same-file diffs: each later entry may depend
  on text introduced by an earlier entry, and an empty-old full replacement
  must store its new lines as the inline source for later appends. New-file
  suggestions compose against the active suggestion buffer; an empty composed
  result stays valid and read-only. Normalize diff text once, in the caller or
  the helper, never both; extraction of already-normalized lines preserves
  meaningful trailing blank lines. A composition that returns to the original
  content retires the preview instead of falling back to a failed match, in
  both inline and split layouts. Split retirement is a handled outcome distinct
  from split failure, so `show_diff` stops instead of falling back to inline
  rendering of the last hunk. Disk-read lines are normalized at their input
  boundary; the retirement check compares composed arrays directly, converting
  only a zero-line result to `{ "" }` for an empty buffer, so a meaningful
  trailing blank line keeps the split visible. Regressions:
  `lua/agentic/ui/diff_preview.test.lua::"composes inline diffs that depend on earlier inserted text"`,
  `::"composes inline diffs after an empty-old full replacement"`,
  `::"keeps a trailing blank line in a composed inline preview"`,
  `::"retires the preview when composed diffs restore original content"`,
  `::"composes same-call diffs on a new-file suggestion"`,
  `::"renders an empty composed suggestion as read-only"`,
  `lua/agentic/ui/tool_call_diff.test.lua::"keeps a trailing blank line when extraction inputs are normalized"`,
  `lua/agentic/ui/diff_split_view.test.lua::"preserves a meaningful trailing blank line"`,
  `lua/agentic/ui/diff_split_view.test.lua::"retires a split when an appended diff restores original lines"`,
  `lua/agentic/ui/diff_split_view.test.lua::"keeps split when composition adds a meaningful trailing blank line"`,
  `lua/agentic/ui/diff_split_view.test.lua::"retires a split when composition restores an empty file"`,
  and
  `lua/agentic/ui/diff_coordinator.test.lua::"retires a split without inline fallback when composition restores original"`.

## Window and layout hard rules

- Foreign buffers in widget windows are redirected via `BufferGuard` to a
  non-widget window in the same tabpage.
- Panel + fold window options (`WidgetLayout.PANEL_WINDOW_OPTS`,
  `Fold.setup_window`) MUST be written via `vim.wo[winid][0]`. See "Banned calls"
  in `lua/agentic/AGENTS.md`. Regression:
  `buffer_guard.test.lua::"does not leak widget window options to the editor window after redirect"`.

## Traps

- `style = "minimal"` on panel windows
  - Stores an empty fold map in the buffer's last-window memory; wipes manual
    folds across reopens.
- Setting `foldmethod` / `foldlevel` unconditionally
  - Only `Fold.setup_window` (in `lua/agentic/ui/tool_call_fold.lua`) is allowed
    to write these. The set-handler triggers even on no-op assigns, closing the
    user's `zo`-opened folds. See ADR 0001.
- Calling `nvim_win_close` or `nvim_win_call` after tabclose
  - Handle returns valid from `nvim_win_is_valid` but segfaults on 0.11.5. Use
    `BufHelpers.is_win_usable(winid)` — validity plus a live tabpage — per
    window, not once at the start of a loop. It backs `WidgetLayout.close`,
    `WidgetLayout.close_optional_window`, the empty-panel close in
    `open_or_resize_dynamic_window`, and both handles in
    `DiffSplitView.clear_split_diff`. A bare `nvim_win_is_valid` is still fine
    for reading geometry and for deciding whether to open a window.
- Restarting the spinner without bumping `StatusAnimation._epoch`
  - `vim.defer_fn` cannot un-queue a callback that already fired, so a `stop` ->
    `start` cycle straddling a fired-but-unrun timer leaves the old callback to
    schedule a second chain: two live chains, double frame rate, and the first
    unreferenced so nothing can cancel it. `start` bumps `_epoch`; `_render_frame`
    returns without rescheduling when its scheduled epoch no longer matches.
    Regression:
    `status_animation.test.lua::"drops a stale frame instead of scheduling a successor"`.
- Two windows holding the chat buffer concurrently
  - Breaks fold-state preservation. ADR 0001.
- `:edit` on a widget buffer
  - Normal `:edit` allocates a separate foreign buffer. The widget buffer keeps
    its identity and `nofile` type. `BufferGuard.on_buf_enter` takes the
    `cur_buf ~= expected` path, restores the widget buffer in its window, and
    `redirect_foreign` moves the foreign buffer to a non-widget window in the
    same tabpage and focuses that destination.
  - The named non-`nofile` in-place replacement branch in
    `BufferGuard.on_buf_enter` still exists, but normal widget operations do not
    reach it.
- A float sized to its content, resized only when it opens
  - `ConfigOptionsModal` rewrites buffer rows and virtual lines in `_render`,
    and `AgentConfigOptions.set_options` replaces the whole option array after a
    config change. Recompute the height in the function that rewrites the
    content; an open-time height goes stale and clips the new rows. Regression:
    `config_options_modal.test.lua::"resizes the window when a rerender changes the content height"`.
- Writing header state back after reading it
  - `WindowDecoration`'s header-state getter hands back the owning widget's own
    `ChatWidget.headers` table, so an in-place mutation is already visible to the
    next reader. Mutate in place; there is no setter and none is needed. A
    copying setter would drop concurrent edits. With no widget owning the bufnr
    the getter deep-copies the module defaults, so a mutation on that path is
    discarded — do not treat the fallback as shared state. Regressions:
    `chat_widget.test.lua::"keeps each widget's header context independent"` and
    `::"hands out a fresh default table per call when no widget owns the bufnr"`.
- Direct `nvim_buf_set_name` for widget buffers
  - Session restore (e.g. `mksession` with `blank` in `sessionoptions`) persists
    agentic buffer names; direct calls raise E95 on reopen. Use
    `WindowDecoration._set_buffer_name`, which renames any pre-existing holder
    to `<name>-old-N`. Regression: `lua/agentic/ui/window_decoration.test.lua`.

## Test invariants

Each invariant has an existing regression test. Deleting one is a behavior
change. MessageWriter-specific invariants live in `agentic-ui-message-writer`.

- Fold survives window close + reopen —
  `tool_call_fold.test.lua::setup_window::"preserves fold ranges across window close + reopen"`.
- Fold creation gated by screen-row count > threshold —
  `tool_call_fold.test.lua::should_fold::"folds when screen-row count exceeds threshold"`.
- Fold counts wrapped rows, not buffer lines (one mega-line still folds) —
  `tool_call_fold.test.lua::should_fold::"folds a single buffer line that wraps past the threshold"`.
- Widget window options do not leak to redirected buffers —
  `buffer_guard.test.lua::"does not leak widget window options to the editor window after redirect"`.

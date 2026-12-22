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
  and
  `lua/agentic/ui/diff_preview.test.lua::"creates suggestion buffer with real text for new files"`

## Diff preview and permission scope

- **First path only.** Providers may send diffs for several paths in one tool
  call or permission request. Preview only the first path group (first file in
  provider diff order, same-file diffs combined) in both layouts; every diff
  renders in the chat Tool Call Block. Extra files would open more split window
  pairs or overwrite the single inline preview buffer. Tests:
  `lua/agentic/ui/diff_coordinator.test.lua::"merges same-file diffs for the first path only"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"previews only the first file's diffs in split layout"`,
  and
  `lua/agentic/ui/diff_coordinator.test.lua::"renders every diff from one permission request in inline layout"`.
- **Permission refresh.** A permission update refreshes rendered diffs from the
  latest provider state, including when the update omits diffs; ordinary updates
  keep rendered diffs frozen. Tests:
  `lua/agentic/ui/message_writer.test.lua::"refreshes rendered diffs for the first permission scope"`,
  `lua/agentic/ui/message_writer.test.lua::"refreshes permission scope from retained latest diffs when update omits them"`,
  and
  `lua/agentic/session_manager.test.lua::"marks first permission updates for rendered scope refresh"`.
- **Lifecycle.** Track the path each tool call displayed and clear it even
  after rendered diffs are emptied. Clear and terminal cleanup use only that
  recorded path, never a tracker fallback. Completion cleans and failure
  discards only a suggestion whose path that call displayed and that still
  belongs to that tool call. Clear checks ownership on the resource being
  cleared: a matching split clears even when another call owns an unrelated
  inline preview, and clearing skips a successor inline preview, split entry,
  or persisted suggestion buffer. Empty-replacement classification uses preview
  content only from the owning tool call; otherwise it checks the original
  target. A pending
  duplicate permission request is ignored before block, history, or
  latest-metadata updates and cancelled without showing a preview or refreshing
  rendered chat diffs. Preview ownership is per session state: a second session
  never overwrites another session's inline preview or suggestion buffer.
  Tests:
  `lua/agentic/ui/diff_coordinator.test.lua::"keeps the displayed path for completion cleanup until forgot"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"does not clear when this tool call displayed nothing"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"does not clear a successor preview"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"clears the displayed path after rendered diffs are emptied"`,
  `lua/agentic/session_manager.test.lua::"cleans the displayed suggestion path after retargeting"`,
  `lua/agentic/session_manager.test.lua::"does not clean a suggestion for a completion with no display"`,
  `lua/agentic/session_manager.test.lua::"does not clear the original preview for a duplicate request"`,
  `lua/agentic/session_manager.test.lua::"ignores duplicate permission updates for a pending tool call"`,
  `lua/agentic/session_manager.test.lua::"does not send cancelled duplicate paths to on_file_edit"`,
  `lua/agentic/session_manager.test.lua::"does not discard a suggestion for a failed call with no display"`,
  `lua/agentic/session_manager.test.lua::"keeps an accepted successor suggestion when an earlier call fails"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"keeps a successor split when an earlier call clears"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"clears a split while another call owns an inline suggestion"`,
  `lua/agentic/ui/diff_preview.test.lua::"skips a second inline owner for an existing-file buffer"`,
  `lua/agentic/ui/diff_preview.test.lua::"cleans only the owning session's same-path suggestion"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps a successor suggestion after an earlier call cleans up"`,
  `lua/agentic/ui/diff_preview.test.lua::"discards a suggestion buffer without promoting it"`,
  and
  `lua/agentic/session_manager.test.lua::"discards the suggestion buffer on failure"`.
- **Composition.** Same-file diffs compose in provider order in both layouts;
  later diffs may depend on earlier inserted text. Skip an empty replacement
  only when the original target and owned preview are empty or absent;
  otherwise render a deletion preview in both layouts. Composition back to
  original content retires the preview without inline fallback; later
  same-file entries continue composing after an intermediate retirement. Resolve
  the preview window before mutating an owned suggestion so a failed no-window
  refresh leaves the previous suggestion intact. New-file suggestions compose
  against their buffer; an empty composed suggestion stays read-only, and a
  successor call with old-text diff does not compose against another call's
  active suggestion. Rejection cleanup deletes only suggestion buffers with no
  disk file, never real loaded buffers. A failed inline append warns that the
  retained preview is partial. Tests:
  `lua/agentic/ui/diff_coordinator.test.lua::"skips empty diff entries"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"keeps an empty replacement deletion preview in inline layout"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"keeps an empty replacement deletion preview in split layout"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"continues same-file composition after an intermediate retirement in split layout"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps a suggestion on another path spelling without a window"`,
  `lua/agentic/ui/diff_preview.test.lua::"classifies suggestion content for empty replacement"`,
  `lua/agentic/ui/diff_preview.test.lua::"ignores another call's empty split when classifying empty replacement"`,
  `lua/agentic/ui/diff_preview.test.lua::"does not compose a successor diff against an unapproved suggestion"`,
  `lua/agentic/ui/diff_preview.test.lua::"composes inline diffs that depend on earlier inserted text"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps a trailing blank line in a composed inline preview"`,
  `lua/agentic/ui/diff_preview.test.lua::"retires the preview when composed diffs restore original content"`,
  `lua/agentic/ui/diff_preview.test.lua::"composes same-call diffs on a new-file suggestion"`,
  `lua/agentic/ui/diff_preview.test.lua::"renders an empty composed suggestion as read-only"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps an unsaved loaded buffer when rejecting a deletion preview"`,
  `lua/agentic/ui/diff_preview.test.lua::"warns and keeps a partial inline preview when an append fails"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps the existing split when an appended diff fails to match"`,
  `lua/agentic/ui/diff_split_view.test.lua::"preserves a meaningful trailing blank line"`,
  and
  `lua/agentic/ui/diff_split_view.test.lua::"retires a split when an appended diff restores original lines"`.

## Window and layout hard rules

- Foreign buffers in widget windows are redirected via `BufferGuard` to a
  non-widget window in the same tabpage.
- Panel + fold window options (`WidgetLayout.PANEL_WINDOW_OPTS`,
  `Fold.setup_window`) MUST be written via `vim.wo[winid][0]`. See "Banned calls"
  in `lua/agentic/AGENTS.md`. Regression:
  `buffer_guard.test.lua::"does not leak widget window options to the editor window after redirect"`.

## Traps

- `vim.fn.bufnr(path)` matches suggestion buffer names like
  `<smart path> (suggestion <state>)`: a plain lookup for an existing file can
  hit a preview buffer. Exclude `_agentic_suggestion_for` buffers or compare the
  suggestion owner. Regressions:
  `lua/agentic/ui/diff_preview.test.lua::"isolates same-path suggestion previews by session state"`
  and
  `lua/agentic/ui/diff_preview.test.lua::"cleans only the owning session's same-path suggestion"`.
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

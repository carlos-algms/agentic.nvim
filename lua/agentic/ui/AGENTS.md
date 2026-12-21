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

- **First path only.** Providers can send diffs for several paths in one tool
  call or permission request, but are assumed to send one path per edit in
  practice. Preview only the first path group (first file in provider diff
  order, same-file diffs combined) in both inline and split layouts; every diff
  renders in the chat Tool Call Block. Showing every file is rejected because
  extra files add split window pairs or overwrite the single inline preview
  buffer. Tests:
  `lua/agentic/ui/diff_coordinator.test.lua::"merges same-file diffs for the first path only"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"previews only the first file's diffs in split layout"`,
  and
  `lua/agentic/ui/diff_coordinator.test.lua::"renders every diff from one permission request in inline layout"`.
- **Permission refresh.** The first permission update refreshes rendered diffs
  from effective latest provider state, including when the update omits diffs;
  ordinary updates keep rendered diffs frozen. Tests:
  `lua/agentic/ui/message_writer.test.lua::"refreshes rendered diffs for the first permission scope"`,
  `lua/agentic/ui/message_writer.test.lua::"refreshes permission scope from retained latest diffs when update omits them"`,
  and
  `lua/agentic/session_manager.test.lua::"marks first permission updates for rendered scope refresh"`.
- **Ownership.** Preview state is keyed by canonical path and owned per tool
  call. Gate every read, write, and clear path, including first diff, append,
  suggestion, existing file, split, inline, clear, and cleanup. Canonicalize
  paths before comparing. A foreign owner warns with owner and requester IDs,
  is never reported as displayed, and never falls through to another layout.
  Tests:
  `lua/agentic/ui/diff_coordinator.test.lua::"does not replace another tool call's split on first diff"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"does not replace another tool call's inline preview on first diff"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"keeps the displayed preview when clearing a rejected same-path tool call"`,
  `lua/agentic/ui/diff_preview.test.lua::"rejects another tool call's first diff on a suggestion"`,
  `lua/agentic/ui/diff_preview.test.lua::"rejects an aliased-path suggestion append from another tool call"`,
  and
  `lua/agentic/ui/diff_split_view.test.lua::"rejects another tool call's first diff on an existing split"`.
- **Lifecycle.** Track the path each call actually displayed and clear that
  instance on permission resolution or terminal cleanup. Retiring a preview
  clears its displayed record. Suggestions keep a persistent per-tool-call
  owner after acceptance clears active preview; retain accepted suggestion
  paths as a set until terminal cleanup; failed calls discard every owned
  suggestion. Cleanup without an accepted or displayed path falls back to the
  latest provider target before rendered data. Tests:
  `lua/agentic/ui/diff_coordinator.test.lua::"remembers the displayed path for completion cleanup after acceptance"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"retains every accepted path for completion cleanup"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps another tool call's accepted suggestion after active preview clears"`,
  `lua/agentic/ui/diff_preview.test.lua::"discards only the owning suggestion without promoting it"`,
  `lua/agentic/session_manager.test.lua::"cleans accepted suggestion path after retargeting"`,
  `lua/agentic/session_manager.test.lua::"cleans all accepted and displayed suggestion paths"`,
  `lua/agentic/session_manager.test.lua::"discards all accepted and displayed suggestion paths on failure"`,
  and
  `lua/agentic/session_manager.test.lua::"deduplicates accepted and displayed cleanup paths"`.
- **Outcomes.** A failed owned append keeps the existing preview and marks it
  incomplete so callers stop later hunks; a failed or thrown first hunk stops
  the sequence; a harmless empty hunk is a no-op and continues. Classify no-op
  and retirement after composition: an existing nonempty target (disk or loaded
  buffer) renders an empty replacement as deletion; owned appends replace the
  composed preview in inline, split, and suggestion paths; only a genuinely
  empty or nonexistent target is a no-op. Retirement is distinct from failure
  and stops without inline fallback. Rejection cleanup deletes only suggestion
  buffers with no disk file, never real loaded buffers. Tests:
  `lua/agentic/ui/diff_preview.test.lua::"keeps the existing split when an appended diff fails to match"`,
  `lua/agentic/ui/diff_preview.test.lua::"marks inline preview incomplete when an append cannot compose and clears it on a later match"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps an existing empty-target preview when appending an empty replacement in inline layout"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps an unsaved loaded buffer when rejecting a deletion preview"`,
  `lua/agentic/ui/diff_preview.test.lua::"returns a no-change outcome for an empty diff"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"stops and keeps the displayed path when an append is incomplete"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"does not open a later hunk alone when the first hunk fails"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"continues after a harmless empty diff entry"`,
  and
  `lua/agentic/ui/diff_coordinator.test.lua::"retires a split without inline fallback when composition restores original"`.
- **Composition and layout parity.** Inline and split compose same-file diffs
  identically; later diffs may depend on earlier inserted text. Normalize diff
  lines once at the input boundary and preserve meaningful trailing blank lines;
  extract already-normalized lines without normalizing again. Composition back
  to original content retires the preview. New-file suggestions compose against
  their buffer; an empty composed suggestion stays read-only. Resolve the target
  window before rewriting an owned suggestion; keep earlier content and mark
  incomplete when no window opens. Tests:
  `lua/agentic/ui/diff_preview.test.lua::"composes inline diffs that depend on earlier inserted text"`,
  `lua/agentic/ui/diff_preview.test.lua::"keeps a trailing blank line in a composed inline preview"`,
  `lua/agentic/ui/diff_preview.test.lua::"retires the preview when composed diffs restore original content"`,
  `lua/agentic/ui/diff_preview.test.lua::"composes same-call diffs on a new-file suggestion"`,
  `lua/agentic/ui/diff_preview.test.lua::"renders an empty composed suggestion as read-only"`,
  `lua/agentic/ui/diff_preview.test.lua::"preserves a same-owner suggestion when refresh cannot open"`,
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

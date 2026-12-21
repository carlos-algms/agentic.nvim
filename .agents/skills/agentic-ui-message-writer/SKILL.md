---
name: agentic-ui-message-writer
description: >
  Rules for chat-buffer content and tool-call rendering. Use before editing
  MessageWriter, PermissionManager, tool-call block rendering, sender headers,
  thinking blocks, auto-scroll, folds, status rows, permission buttons, or chat-
  buffer tool-call tests.
---

# Agentic UI Message Writer

This skill covers chat-buffer content state. For widget windows, layout,
fallback windows, hidden floats, and buffer redirection, see
`lua/agentic/ui/AGENTS.md` and skill `agentic-ui-widget-lifecycle`.

## Hard rules

- `wrap` stays on.
- Cursor positioning is `G0zb`, not `G$zb`.
- Cursor sits on the trailing `""` line below the last block, never inside a
  tool-call block.
- `scrolloff = 4` on chat keeps room for spinner virt_lines above the cursor.
- Auto-scroll captures before mutation and applies after mutation in the same
  tick. No `vim.schedule` between them.
- The `_capture_scroll` / `_apply_scroll` pair is needed only when a mutation
  changes the buffer's line count. A rewrite that keeps the line count
  (`repaint_status_row`) skips it.
- Tool-call body updates replace only the body between stable anchor pads.
- Manual folds only. Never `foldexpr`; read ADR 0001 before proposing foldexpr
  workarounds.
- `tracker.rendered_button_count` is render-path-only state.

## Tool-call layout

```text
row 0          header         rewritten on every update, NOT folded
row 1          "" top_pad     fold start anchor
row 2..M-1     body           replaced on every update
row M          "" bottom_pad  fold end anchor
row M+1..M+K   permission     K rows: N button rows + N empty spacer rows
row M+K+1      status row     real text, outside the fold
```

Pinned by, in `lua/agentic/ui/message_writer.test.lua`:
`::"emits anchor pad lines around the body in every block"` (pads) and
`::"writes pending status word as real text at row N"` (status row).

- `K = 2 * N` for N permission options.
- Permission rows are outside the fold.
- `MessageWriter:_render_permission_section` owns all permission rows plus the
  status row.
- Pads are unconditional.
- Header is rewritten because providers send placeholder titles before final
  titles.

## Permission rows

- Buttons live one-per-row between `bottom_pad` and the status row.
- Empty spacer rows sit between buttons, with one trailing spacer above the
  status row.
- Digit keymaps are bound only while a block is focused.
- Cycle keys and `<CR>` are row-gated to button rows or the focused block's
  status row.
- Spacer rows fall through to default motion.
- Focus transition repaints old and new status rows.

Regression anchors:

- `permission_manager.test.lua::digit keymap lifecycle::"rebinds digit keymaps with new mapping after focus transition"`
- `permission_manager.test.lua::bracket cycle::"focus transition triggers exactly 2 status-row repaints"`

## Special write paths

Use only the normal write path outside these cases.

| Method                     | When to use                                               |
| -------------------------- | --------------------------------------------------------- |
| `write_structural_message` | Welcome banner on session open; banner before restore     |
| `write_restoring_message`  | Per-message replay during session restore                 |
| `replay_history_messages`  | Provider switch only; bulk repaint from in-memory history |

- Outside restore/provider-switch, use `write_message_chunk` or
  `write_tool_call_block`.
- `replay_history_messages` does not re-issue ACP `send_prompt`.
- `write_restoring_message` calls `write_message()`, not
  `write_message_chunk()`. Each replayed `user_message_chunk` becomes its own
  message; chunks are not reassembled. Pinned by, in
  `lua/agentic/session_manager.test.lua`:
  `::"renders replay chunks as formatted messages"`.
- Adding a bulk-write path requires a new row here and a test.

## Sender classification

`MessageWriter:_maybe_write_sender_header` maps `update.sessionUpdate` to
sender. New ACP update types must be classified here or they get no header.

```text
user_message_chunk     -> user
agent_message_chunk    -> agent
agent_thought_chunk    -> agent
tool_call              -> agent
plan                   -> no header
```

Pinned by, in `lua/agentic/ui/message_writer.test.lua`:
`::"writes user header on first user_message_chunk"`,
`::"writes agent header on first agent_message_chunk"`,
`::"writes agent header before tool call block"`,
`::"skips header for plan updates"`. No test pins `agent_thought_chunk`; add one
before changing it.

Thinking blocks reuse one extmark in `NS_THINKING`. Any non-thought write must
clear thinking state first or the next thought extends the wrong extmark.

## TodoList

- `TodoList` owns `ChatWidget.buf_nrs.todos`.
- It opens after diagnostics in `WidgetLayout`.
- It is gated by `Config.windows.todos.display`.
- It stays hidden until the first Plan event.
- It auto-closes when all tasks complete.
- It has no keymaps.

## Traps

- `vim.schedule` between mutation and `G0zb`: redraw can run with stale topline.
- Replacing the whole tool-call range: manual fold dies.
- Re-rendering tool-call body after `tracker.diffs` is non-empty: preview
  consistency breaks. Once a diff exists, refresh only header/status.
- Freeze rendered state, never provider state. When a field must stay
  immutable for display or preview, keep it as the render snapshot and store a
  separate latest provider value for hooks, history, and completion. A present
  collection field replaces wholesale, including an empty list; an omitted
  field keeps the prior latest value. A partial-merge freeze preserves only
  values that were already set, so a later resolved value replaces a missing
  one. Keep resolved latest paths separately from the diff list so clearing
  diffs without replacement paths still notifies every prior file; preserve all
  provider `locations` paths in `file_paths`. Permission previews and hooks read
  latest provider state, not the frozen render snapshot; a location-only update
  retargets latest diffs and replaces latest paths. History records use latest
  provider data for their rendered fields so provider handoff replays the final
  state; replay itself preserves supplied latest metadata, renders supplied
  rendered fields, and clears latest hook paths so replayed IDs never dispatch
  inherited hooks. Replayed trackers drop inherited hook metadata on the first
  live update reusing the id and never fall back to rendered historical diffs
  or paths on later updates. Regressions:
  `lua/agentic/ui/message_writer.test.lua::"keeps rendered diffs after an update carries new diffs"`,
  `::"keeps latest provider data when an update omits it"`,
  `::"replaces latest diffs with an explicit empty list"`,
  `::"retargets latest paths on a location-only update"`,
  `::"resolves all location paths when diffs are absent"`,
  `::"keeps all latest paths when a clear omits paths"`,
  `::"keeps supplied latest metadata and rendered fields on replay"`,
  `::"drops replayed hook metadata when a live update reuses the id"`,
  `::"does not restore historical path after a later live update"`,
  `lua/agentic/session_manager.test.lua::"notifies all latest paths when completion clears diffs"`,
  `lua/agentic/session_manager.test.lua::"stores latest provider diffs in history for replay"`,
  and `lua/agentic/session_manager.test.lua::"prefers latest update diffs for on_file_edit"`.
- Presence, not length, decides collection replacement: a present empty list
  clears `file_paths` and location-derived latest paths; omitted keeps prior.
  Merge diffs and location paths for hooks; retarget per-file diff paths only
  when the call is unambiguously single-file. Tests:
  `lua/agentic/ui/message_writer.test.lua::"clears location paths when an explicit empty list replaces them"`,
  `::"preserves diff paths when an explicit empty location list clears locations"`,
  `::"keeps a retained pathless diff path when empty locations clear"`,
  `::"keeps rawInput target independent of diff and locations"`,
  `::"keeps raw target when a location update repeats the diff path"`,
  `::"preserves raw target when a diff update repeats the same target"`,
  `::"abandons raw target when a location update retargets a single-file edit"`,
  `::"abandons raw target when replacement diffs move to a new location"`,
  `::"includes location paths alongside diff paths"`,
  `::"preserves per-file diff paths on a multi-file location-only update"`,
  `::"uses stored locations when retargeting a diff path"`,
  and `lua/agentic/acp/acp_client.test.lua::"emits empty location paths when locations is explicitly empty"`.
- The first permission update refreshes rendered diffs from the effective
  latest state so files added or changed by an earlier ordinary update appear
  in chat even when the permission request omits diffs; ordinary non-permission
  updates keep rendered diffs frozen. Tests:
  `lua/agentic/ui/message_writer.test.lua::"refreshes rendered diffs for the first permission scope"`,
  `lua/agentic/ui/message_writer.test.lua::"refreshes permission scope from retained latest diffs when update omits them"`,
  and
  `lua/agentic/session_manager.test.lua::"marks first permission updates for rendered scope refresh"`.
- A failed owned same-file append keeps the existing preview and returns an
  incomplete outcome instead of falling back to the original source or replacing
  earlier annotations; the coordinator stops later hunks and keeps the displayed
  path. Tests:
  `lua/agentic/ui/diff_preview.test.lua::"keeps the existing split when an appended diff fails to match"`,
  `lua/agentic/ui/diff_preview.test.lua::"marks inline preview incomplete when an append cannot compose and clears it on a later match"`,
  `lua/agentic/ui/diff_preview.test.lua::"marks a suggestion incomplete when an appended diff cannot match and clears on a later match"`,
  `lua/agentic/ui/diff_split_view.test.lua::"marks a split incomplete when an appended diff cannot match and clears it on a later match"`,
  and
  `lua/agentic/ui/diff_coordinator.test.lua::"stops and keeps the displayed path when an append is incomplete"`.
  A failed first hunk stops the sequence instead of opening a later hunk alone,
  and a thrown hunk also stops while keeping earlier previews. A harmless empty
  hunk is a distinct no-op outcome and does not stop later hunks, but classify
  it after checking any composed preview: an existing nonempty target (disk or
  loaded buffer) renders an empty replacement as deletion, and owned appends
  clear or replace the composed split, inline, or suggestion preview; only a
  genuinely empty target is a no-op; repeated empty replacements of an already
  empty owned split still reach the replacement path. Rejection cleanup deletes
  only a suggestion buffer with no disk file, never a real loaded buffer with
  unsaved work. A suggestion refresh resolves the window before rewriting and
  keeps earlier content with an incomplete outcome when no window opens. Tests:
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
- Duplicate permission requests hit the pending map before hooks, preview show,
  or duplicate-callback clear; reject them and restore the pre-update provider
  snapshot so the cancelled request's extra paths cannot reach later hooks.
  The pending original keeps its displayed path and split. Permission-origin
  updates for a pending call are skipped before message rendering. Rejection
  classification uses the selected option's `kind`, not option IDs. Tracker
  rendered and latest fields, raw target, and the chat-history record all roll
  back to the pre-update snapshot. Tests:
  `lua/agentic/session_manager.test.lua::"rejects duplicate permission requests without touching the preview"`,
  `lua/agentic/session_manager.test.lua::"restores provider state when rejecting duplicate permission metadata"`,
  and `lua/agentic/ui/permission_manager.test.lua::"reports pending requests by tool call id"`.
- Overwriting status/button rows while permission is pending: buttons disappear
  until the next focus repaint. Use `_render_permission_section`.

## Test invariants

Each invariant has an existing regression test. Deleting one is a behavior
change.

- Fold survives close and reopen.
- Fold creation is gated by screen-row count.
- Fold counts wrapped rows, not buffer lines.
- Status row and permission rows are real text rendered per state.
- Block range extmark grows by K on permission render.
- Focus transition triggers exactly two status-row repaints.
- Digit keymap dispatches the focused block option.
- Bracket cycle wraps and no-ops when pending is empty.
- Concurrent permission map preserves insertion order and supports out-of-order
  resolve.
- Sender headers deduplicate consecutive same-sender writes.
- Auto-scroll threshold preserves reading position and permission-row cursor.
- Thinking state clears on non-thought writes.

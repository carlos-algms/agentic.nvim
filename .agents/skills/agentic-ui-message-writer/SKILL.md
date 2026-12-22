---
name: agentic-ui-message-writer
description: >
  Rules for chat-buffer content and tool-call rendering. Use before editing or
  debugging MessageWriter, PermissionManager, tool-call blocks, sender headers,
  thinking blocks, auto-scroll, folds, status rows, status animation,
  permission buttons, or chat-buffer tool-call tests; mistakes corrupt folds or
  hide permission buttons.
---

# Agentic UI Message Writer

For widget windows, layout, fallback windows, hidden floats, and buffer
redirection, see `lua/agentic/ui/AGENTS.md` and skill
`agentic-ui-widget-lifecycle`.

## Hard rules

- Keep `wrap` on.
- Position the cursor with `G0zb`, not `G$zb`.
- Keep the cursor on the trailing `""` line below the last block, never inside a
  tool-call block.
- Set `scrolloff = 4` on chat to leave room for spinner virt_lines below the
  cursor.
- Capture auto-scroll state before a mutation and apply it after the mutation in
  the same tick. No `vim.schedule` between them. A mutation that keeps the line
  count (`repaint_status_row`) skips the capture/apply pair. The threshold must
  preserve reading position and the permission-row cursor.
- Replace only the body between stable anchor pads on tool-call updates.
- Use manual folds only. Never `foldexpr`; read ADR 0001 before proposing
  foldexpr workarounds. Gate fold creation by rendered screen-row count, counting
  wrapped rows rather than buffer lines.
- Treat the block's `rendered_button_count` as render-path-only state.

## Tool-call layout

```text
row 0          header         rewritten on every update, NOT folded
row 1          "" top_pad     fold start anchor
row 2..M-1     body           replaced on every update
row M          "" bottom_pad  fold end anchor
row M+1..M+K   permission     K rows: N button rows + N empty spacer rows
row M+K+1      status row     real text, outside the fold
```

- `K = 2 * N` for N permission options.
- Keep permission rows outside the fold; keep pads unconditional.
- Rewrite the header because providers send placeholder titles before final
  titles.
- Grow the block range extmark by `K` on permission render.
- Let `MessageWriter:_render_permission_section` own all permission rows and
  the status row.

## Permission rows

- Put one button per row between `bottom_pad` and the status row.
- Put empty spacer rows between buttons and one trailing spacer above the status
  row.
- Bind digit keymaps only while a block is focused.
- Gate cycle keys and `<CR>` to button rows or the focused block's status row.
- Let spacer rows fall through to default motion.
- Repaint old and new status rows on focus transition.
- Preserve insertion order in the concurrent permission map and support
  out-of-order resolve.
- Wrap cycle focus at both ends; make it a no-op when no permission is pending.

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
  message; do not reassemble chunks.
- Adding a bulk-write path requires a new row here and a test in a
  `describe()` block named after the invariant it protects.

## Sender classification

`MessageWriter:_maybe_write_sender_header` maps `update.sessionUpdate` to sender.
Classify new ACP update types here; unlisted types fall back to `agent`. Only
`plan` writes no header.

```text
user_message_chunk     -> user
agent_message_chunk    -> agent
agent_thought_chunk    -> agent
tool_call              -> agent
plan                   -> no header
```

Deduplicate consecutive same-sender writes.

Thinking blocks reuse one extmark in `NS_THINKING`. Any non-thought write must
clear thinking state first or the next thought extends the wrong extmark.

## TodoList

- `TodoList` owns `ChatWidget.buf_nrs.todos`.
- It opens after diagnostics in `WidgetLayout`.
- It is gated by `Config.windows.todos.display`.
- It stays hidden until the first Plan event.
- It closes on the next prompt submit when all tasks are complete
  (`close_if_all_completed`); `/new` bypasses it.
- It adds no TodoList-specific keymaps; shared widget and diff keymaps apply.

## Traps

- `vim.schedule` between mutation and `G0zb`: redraw can run with stale topline.
- Replacing the whole tool-call range: the manual fold dies.
- Re-rendering a tool-call body after its rendered diffs exist: preview
  consistency breaks. Once a diff exists, later ordinary updates refresh only
  header and status; the first permission update refreshes rendered diffs from
  the effective latest state.
- Freeze rendered state, never provider state. Keep rendered diffs separate from
  latest provider diffs and paths used by hooks, history, and cleanup. A
  permission update refreshes rendered diffs; ordinary updates keep them frozen.
  Provider path rules: skill `agentic-acp-protocol-flow`, reference
  `references/tool-calls-permissions.md`. Preview composition, ownership, and
  suggestion cleanup: skill `agentic-ui-widget-lifecycle`, reference
  `references/diff-preview.md`.
- Overwriting status/button rows while permission is pending: buttons disappear
  until the next focus repaint. Use `_render_permission_section`.
- Restarting the spinner without bumping `StatusAnimation._epoch`: `vim.defer_fn`
  cannot un-queue an already-fired callback, so a `stop` -> `start` cycle
  straddling a fired-but-unrun timer leaves the old callback to schedule a
  second chain: double frame rate and an unreferenced chain that cannot be
  cancelled. `start` bumps `_epoch`; `_render_frame` returns without rescheduling
  when its scheduled epoch no longer matches.

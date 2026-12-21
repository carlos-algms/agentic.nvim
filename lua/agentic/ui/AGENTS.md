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

## Window and layout hard rules

- Foreign buffers in widget windows are redirected via `BufferGuard` to a
  non-widget window in the same tabpage.

Layout, fold, and decoration traps: skill `agentic-ui-widget-lifecycle`.
Chat content and permission traps: skill `agentic-ui-message-writer`.

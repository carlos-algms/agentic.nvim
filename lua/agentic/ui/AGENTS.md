# UI / chat buffer

Rules for `lua/agentic/ui/`. Read the code before changing behavior.

Ownership: `SessionManager`'s `@class` fields list what each session owns.
`ChatWidget` owns only the buffers and windows (`buf_nrs`, `win_nrs`).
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
  previews use a suggestion buffer. Neither uses the chat buffer.

## Window and layout hard rules

- Redirect foreign buffers in widget windows via `BufferGuard` to a non-widget
  window in the same tabpage.

Layout, fold, and decoration traps: skill `agentic-ui-widget-lifecycle`.
Chat content and permission traps: skill `agentic-ui-message-writer`.

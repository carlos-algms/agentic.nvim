# Utils

Shared helpers. Many modules depend on them, so a signature change here reaches
every caller: grep for the symbol and read each call site before changing it.

## BufHelpers

`lua/agentic/utils/buf_helpers.lua` wraps Neovim calls that differ between
versions or that are unsafe on stale handles. Root `AGENTS.md` bans the raw
calls; reasons are in `docs/reference/runtime-bans.md`.

- `keymap_set` / `keymap_del` pick `buf` or `buffer` per Neovim version.
- `keymap_del` already wraps `vim.keymap.del` in `pcall`. Do not add another
  `pcall` around it unless you handle a separate failure.
- `is_win_usable` checks validity and a live tabpage. Use it for any handle held
  across an event boundary.
- `find_visible_win` replaces `vim.fn.bufwinid`. It skips non-focusable and
  `hide` windows and takes an optional tabpage.
- `win_set_width` / `win_set_height` hold the version gate for
  `nvim_win_resize` (0.13+).

## Hooks

`Hooks.invoke` payloads carry normalized session fields (`session_id`,
`session_key`, ...). `on_create_session_response` also carries the raw ACP
response as `data.response`; `on_session_update` and `on_request_permission`
carry their raw object as `data.update` and `data.request`. Keep the raw object
next to the normalized fields.

`Hooks.invoke` accepts a data factory resolved inside the scheduled callback for
live editor state. `on_file_edit` captures the buffer handle, path, and session
identity at completion, then validates at execution that the same handle is
still valid, loaded, and bound to that path. Otherwise it passes `nil`; never
resolve a later buffer.

`Hooks.invoke` is fire-and-forget: it defers through `vim.schedule` and drops
the return value. `Hooks.invoke_sync` waits and returns its value; use it only
for hooks typed in `Hooks.SyncName`. Calling `invoke` on a sync hook returns
`nil` and runs after the prompt is sent. Calling `invoke_sync` on a notification
hook lets a slow notification delay the prompt.

A sync hook runs user code inline and can mutate or destroy the caller
mid-operation. `SessionManager:_handle_input_submit` re-checks `_destroyed`
after `Hooks.invoke_sync`; any long-lived caller of a sync hook must do the same.

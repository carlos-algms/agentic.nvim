# Runtime rules for `lua/agentic/`

Apply to every file under `lua/agentic/`. Folder rules add to these:
`ui/AGENTS.md`, `acp/AGENTS.md`, `utils/AGENTS.md`.

## Session-keyed ownership

Key ownership by **session**, never tabpage. `SessionRegistry` maps an integer
session key to a `SessionManager`; placement derives live from
`ChatWidget:get_visible_tab_id()`. Never store a tabpage handle. A session can be
visible in any tabpage or none, and keeps generating while hidden. See ADR 0008.

`AgentInstance` owns one shared ACP subprocess per provider. Each
`SessionManager` owns one ACP session id on that shared client. See ADR 0004.
`SessionManager`'s `@class` fields list everything a session owns.

`SessionRegistry.show_session` is the only path that switches a session between
tabpages; it enforces the ADR 0008 invariants. `ChatWidget:show` is also called
in place by `rerender`, `rotate_layout`, and the clipboard paste handler. ADR
0008 states why each cannot move a widget. Any new direct caller needs the same
proof.

- **A session may have no window.** `get_visible_tab_id()` returns `nil` for a
  background session. Nil-check and degrade; never assume a window exists.
- **Never capture liveness across an async boundary.** A scheduled callback can
  outlive the session that queued it. Re-check `SessionManager._destroyed` and
  re-resolve subscribers and windows inside the callback, not at schedule time.

## Scoped storage

Use the narrowest valid scope. Store per-session state on the owning instance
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
- Write window-local options through `vim.wo[winid][0]`. Root `AGENTS.md` bans
  the raw alternatives.
- Prefer buffer-local autocommands.
- `vim.t[tabpage].agentic_last_session_key` holds one session key so a tab can
  reopen the chat a starting session displaced.

## Logger

`Logger` exposes only `debug()`, `debug_to_file()`, and `notify()`. There is no
`warn()`, `error()`, or `info()`. `debug()` and `debug_to_file()` print only
when `Config.debug` is set.

## Detail references

- Resolving a session: skill `agentic-session-lifecycle`
- Provider switch: skill `agentic-acp-protocol-flow`, reference
  `references/provider-switch-options.md`
- Tool-call diff and permission state: skill `agentic-acp-protocol-flow`,
  reference `references/tool-calls-permissions.md`
- Diff preview lifecycle and composition: skill `agentic-ui-widget-lifecycle`,
  reference `references/diff-preview.md`
- Neovim API facts: skill `agentic-neovim-documentation`
- Banned calls and reasons: `docs/reference/runtime-bans.md`

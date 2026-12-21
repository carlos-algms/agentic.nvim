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
- Write window-local options through `vim.wo[winid][0]` — see the banned calls
  in root `AGENTS.md`.
- Prefer buffer-local autocommands.
- `vim.t[tabpage].agentic_last_session_key` holds one session key.
  When a starting chat moves, the former tab can still reopen the chat it displaced.
  Regression:
  `tests/integration/test_multi_session.lua::"keeps a previous chat recoverable when the starting chat moves away"`.

## Logger

`Logger` only has `debug()`, `debug_to_file()`, and `notify()`. There is no
`warn()`, `error()`, or `info()`. `debug()` and `debug_to_file()` print only when
`Config.debug` is set.

## Detail references

- Resolving a session: skill `agentic-session-lifecycle`
- Neovim API facts: skill `agentic-neovim-documentation`, reference
  `references/neovim-api-facts.md`
- Banned calls, reasons and regression tests: skill `agentic-lua-class`,
  reference `references/runtime-bans.md`

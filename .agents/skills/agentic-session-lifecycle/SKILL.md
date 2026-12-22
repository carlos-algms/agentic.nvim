---
name: agentic-session-lifecycle
description: >
  Session resolution entry points on SessionRegistry. Use before editing or debugging
  session_registry, session_manager, session_starter, session_navigation,
  session_restore, or any code that resolves or creates a session.
---

# Session resolution

Use `SessionRegistry` entry points. Among the four below, only
`resolve_or_create` creates. Other creation paths:
`create_with_current_session_guard` (`Agentic.new_session`), `replace`
(replacement target), and reconnect replacement. Pick in this order:

1. You hold a known session key: `get(session_key)`. Returns the exact
   registered session or `nil`; never creates and changes neither placement nor
   recency.
2. The command should open a chat, creating one if needed:
   `resolve_or_create()`. With `settings.new_session_per_tab`, use the visible
   or remembered chat for this tab. With the setting disabled, use `current()`.
   Creation starts work on a provider subprocess.
3. The action must stay in the current tabpage: `visible_here()`. Returns the
   session visible in the current tabpage or `nil`.
4. Otherwise: `current()`. Returns `visible_here()`, falling back to the
   registered most-recent session. Never creates. Default choice.

All four return `SessionManager|nil`, including `resolve_or_create`:
`SessionRegistry.create` returns `nil` when
`ACPHealth.check_configured_provider()` fails. Nil-check every bare return.

`resolve_or_create(callback)` invokes an optional callback with the session
selected under `settings.new_session_per_tab`. It `pcall`s the callback: errors
go through `Logger.notify` and are not re-raised. Do not rely on an error
escaping the callback to abort the caller.

## Apply the entry point per call site

- `Agentic.close`, `Agentic.rotate_layout`, and `Agentic.destroy_session()`
  without a key use `visible_here()`. The `new_session()` keep-or-destroy prompt
  also stays in the current tab and may use that tab's remembered chat. Global
  recency lets an empty tab destroy another tab's chat.
- `SessionNavigation.next` and `SessionNavigation.previous` use `current()` as
  the starting point for global navigation.
- Clipboard paste closures resolve a widget through `WidgetRegistry`, then use
  `get(session_key)`. They run on every `vim.paste` and must not create a
  session.
- `SessionRegistry.show_session` checks for a failed startup before changing
  windows. A creation-response hook can navigate while deferred failure cleanup
  still holds the failed chat in the registry.
- `Agentic.new_session` uses `create_with_current_session_guard`: resolves the
  current tab's session, asks keep/destroy, then calls `SessionRegistry.create`.
- `SessionRegistry.replace` creates a target through `SessionRegistry.create`
  for restore, provider switch, and slash `/new`. Reconnect replacement calls
  `SessionRegistry.create` directly.

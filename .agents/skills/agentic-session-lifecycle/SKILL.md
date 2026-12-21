---
name: agentic-session-lifecycle
description: >
  Session resolution entry points on SessionRegistry. Use before editing
  session_registry, session_manager, session_starter, session_navigation,
  session_restore, or any code that resolves or creates a session.
---

# Session resolution

Four entry points on `SessionRegistry`. Only one creates. Pick in this order:

1. You hold a known session key -> `get(session_key)`. Exact registered session,
   else `nil`. Never creates, and changes neither placement nor recency.
   Regressions:
   `lua/agentic/session_registry.test.lua::"returns the registered session without changing recency or placement"`
   and `::"returns nil for an unknown key without creating a session"`.
2. The command should open a chat, creating one if needed -> `resolve_or_create()`.
   With `settings.new_session_per_tab`, use the visible or remembered chat for this tab.
   With the setting disabled, use `current()`.
   Creation starts work on a provider subprocess.
   Regression:
   `tests/integration/test_multi_session.lua::"reopens the current tab's hidden chat after using another tab"`.
3. The action must stay in the current tabpage -> `visible_here()`. Session
   visible in the current tabpage, else `nil`.
4. Otherwise -> `current()`. `visible_here()`, falling back to the registered
   most-recent session. Never creates. **This is the default choice.**

Worked examples:

- `Agentic.close`, `Agentic.rotate_layout`, and `Agentic.destroy_session()` without a key use `visible_here()`.
  The `new_session()` keep-or-destroy prompt also stays in the current tab and can use its remembered chat.
  Using global recency in either destructive path lets an empty tab destroy another tab's chat.
  Regressions:
  `tests/integration/test_multi_session.lua::"does not destroy another tab's chat from an empty tab"`
  and `::"starts a new session in an empty tab without asking to destroy another"`.
- `SessionRegistry.show_session` must check for a failed startup before changing windows.
  The creation-response hook can navigate while deferred failure cleanup still holds the failed chat in the registry.
  Regression:
  `tests/integration/test_multi_session.lua::"keeps the visible chat when a failure hook navigates to a failed chat"`.
- `SessionNavigation.next` and `SessionNavigation.previous` use `current()` as the starting point for global navigation.
- Clipboard paste closure — resolves a widget through `WidgetRegistry`, then
  uses `get(session_key)`. Runs on every `vim.paste` and must not create
  anything. Regression:
  `lua/agentic/agentic.test.lua::"does not create a session from clipboard callbacks"`.

All four return `SessionManager|nil`, `resolve_or_create` included:
`SessionRegistry.create` returns `nil` when
`ACPHealth.check_configured_provider()` fails, so an unconfigured user gets `nil`
from the creating entry point too. Nil-check every bare return.

`resolve_or_create(callback)` takes an optional callback, invoked with the
session selected under `settings.new_session_per_tab`. It is `pcall`ed: a callback error is reported through
`Logger.notify` and NOT re-raised, so the caller sees a normal return. Do not
rely on an error escaping the callback to abort the caller.

# 0008. Session-keyed ownership

- Status: accepted
- Last updated: 2026-12-15
- Related: PR #283, PR #261, issue #282, issue #302

## Context

Ownership was keyed by tabpage handle: `SessionRegistry` mapped a handle to a
`SessionManager`, `ChatWidget` stored its birth handle, `vim.t[tab]` held header
and diff state, and a `TabClosed` autocmd destroyed the tab's session. Observed
failures:

- `:tabclose` killed a generating session and its provider-side ACP session.
- A session's only address was the handle it was born with, so it could never be
  moved or reopened elsewhere.
- One conversation per tab, so `new_session` and `restore_session` had to
  destroy the current one. `SessionRestore` prompted "cancel or clear and
  restore" purely for lack of anywhere else to restore into.
- `vim.fn.bufwinid` "Only deals with the current tabpage", and 12 lookups used
  it. A session rendering while the user sat elsewhere resolved no window: no
  winbar, no diff, no cursor diagnostics.
- `vim.t` returns copies, so nested header mutation silently did not persist.

## Current decision

Sessions own their state. The chat window determines where the session is visible.
A tab remembers one session key to reopen.

**Identity.** `SessionRegistry.sessions` is a strong table keyed by an
incrementing integer. `create` assigns `session_key` _after_
`SessionManager:new` returns. `SessionRegistry.show_session` repoints
`_most_recent` before the first show, while `_previous_most_recent` preserves
the displaced session as the size donor exposed by `SessionRegistry.list`.

**Startup has separate owners.** `AgentInstance` owns the shared client and
provider process. `SessionRegistry` injects that client into an inert manager,
then calls static `SessionStarter.start`. The registry owns the returned
attempt; the manager knows no starter and adopts one result.

**Placement is derived.** `ChatWidget:get_visible_tab_id()` resolves the tabpage
from the chat window; `is_open` is `get_visible_tab_id() ~= nil`.
`WidgetRegistry` maps widget buffer number to widget, so buffer-scoped code
(`WindowDecoration`, `BufferGuard`) reaches its widget without a handle. Buffer
numbers are global, so that map is legitimately module-level.

**Three resolution functions, one of which creates.** `visible_here()` scans the
current tabpage; `current()` adds a `_most_recent` fallback;
`resolve_or_create()` adds creation. The verbose name is load-bearing: four call
sites reached for a short `resolve` and each silently spawned a provider
subprocess.

**Opening a chat defaults to the current tab.**
With `settings.new_session_per_tab`, `SessionRegistry.resolve_or_create` uses the visible chat, the remembered chat, or a fresh chat.
Disabling the setting restores the global recency fallback.
The fallback moved another tab's chat when opening a chat in an empty tab (#302).
The `new_session()` prompt and implicit destruction use only the current tab, independently of the setting.
With tab-local resolution enabled, toggle can reopen the prior chat after a startup failure if it still belongs to that tab.

**`show_session` is the only path that SWITCHES a session between tabpages.** It
hides every other session in the current tabpage, hides the target if visible in
a different one, repoints `_most_recent`, then shows. Those first two steps are
the invariant — **at most one visible widget per tabpage, at most one tabpage
per session** — and siting them here makes "hide before show" structural, which
`ChatWidget.size` inheritance depends on. Every entry point that surfaces a
session elsewhere routes through it.

Three sites call `ChatWidget:show` directly. Each re-renders in place, so none
can break the invariant; a fourth needs the same proof.

| Site                            | Why it is safe                                                  |
| ------------------------------- | --------------------------------------------------------------- |
| `ChatWidget:rerender`           | Returns early unless `get_visible_tab_id()` is non-nil.         |
| `ChatWidget:rotate_layout`      | Same widget, and its caller resolves through `visible_here()`.  |
| `init.lua` clipboard `on_paste` | Resolves via `WidgetRegistry` from the buffer under the cursor. |

**Sessions outlive tabpages.** No `TabClosed` autocmd. A hidden session keeps
generating. Destruction is explicit or part of replacement rollback/commit.
`SessionRegistry.destroy` removes the key before manager teardown.

**Conversation changes are transactional.** `/new`, provider switch, and restore
keep the source until the target is ready. Failure destroys only a target
created by that transaction. A visible commit shows the target before applying
the source lifecycle, preserving widget size. `/new` and restore ask whether to
keep the source in the background or destroy it, with retention offered first.
Hidden replacements stay hidden. Without a source, the ready target is shown
directly. Existing targets are reused, not reloaded or owned by the new
transaction.

**Restore creates no placeholder.** The cross-provider picker requests listings after provider selection.
`AgentInstance` stops a client started solely for listing after its last listing finishes, unless a regular caller has acquired it.
A saved row keeps its provider name and ACP session ID because different providers can return the same ID and a listing client can be released before selection.
Selecting a live chat opens its existing widget.
Selecting saved history loads one target unless its client already claims the ID.
Title and timestamp are optional local metadata.

**State lives public on its owning instance.** `ChatWidget.headers` and
`DiffCoordinator.diff_state` are mutated in place. `.luarc.json` sets
`doc.privateName = ["_*"]` with `groupSeverity.strict = "Error"`, so a
cross-module read of an underscore field fails `make luals` — public is required
here, not preferred. These are real tables, not `vim.t` copies, so the old
write-back rule is deleted.
The remembered session key is the only value held in `vim.t` and is read as a scalar.

**Window lookups span tabpages.**
`BufHelpers.find_visible_win(bufnr, preferred_winid, tabpage)` replaced every
`bufwinid` call: it filters non-focusable and `hide` windows (the hidden float
is both), prefers the owning widget's window, and can be restricted to one
tabpage. Rendering never moves focus — `DiffPreview`, `DiffSplitView` and
`HunkNavigation` write through `nvim_win_call`.

**Async callbacks re-check liveness, never capture it.** A callback can outlive
what it closed over. `SessionManager._destroyed` is set at the top of `destroy`
and checked _inside_ every handler and scheduled callback;
`ACPClient:__with_subscriber` re-resolves `subscribers[session_id]` inside its
scheduled callback, closing the whole class at one site; `SessionStarter` owns
startup cancellation and late-response cleanup; `StatusAnimation._epoch`
(bumped by `start`) invalidates a frame queued before a restart, while `stop`
clears `_state` so a queued frame returns without rescheduling.

`on_request_permission` cannot simply return: it owes a JSON-RPC response, and
the provider subprocess is shared across sessions (ADR 0004), so an unanswered
request outlives its session. Both liveness gates answer
`outcome = "cancelled"`. A nil option id anywhere in that chain means cancelled
— `selected` with no `optionId` is not a valid `RequestPermissionOutcome`, and
`PermissionManager:clear` resolves pending requests with nil during teardown.

The registry cancels its start attempt before manager teardown. The attempt
cancels a claimed provider session once and rejects late responses.

**Destroying a session must not take a tabpage with it.** `ChatWidget:destroy`
runs `_ensure_fallback_window` (shared with `hide`) in the widget's _own_
tabpage before closing, and before `WidgetRegistry.unregister` — otherwise
`find_first_non_widget_window` stops recognising the widget's own windows and
hands one back.

**Identity is published.** Every hook payload carries `session_key`, stable for
life. `tab_page_id` survives as placement only, nil for a background session;
`on_response_complete` resolves it inside its deferred callback, so it reports
completion-time placement. Buffer names gain the key suffix once more than one
session exists, through `WindowDecoration.render_header` and
`WindowDecoration.refresh_buffer_names` (scheduled from
`SessionRegistry.destroy`). `name_suffixed` latches on the widget, so a
surviving widget keeps its suffix after other sessions are destroyed.
`ChatHistory.title` is written from the first prompt to label `select_session`
rows.

## Consequences

- A session can generate with no window anywhere. Code assuming a visible window
  must nil-check `get_visible_tab_id()` and degrade.
- Nothing reaps sessions. A user who never calls `destroy_session` accumulates
  additive sessions on the shared subprocess (ADR 0004). Provider switch and the
  explicit destroy choice from `/new` or restore remove their source.
- `_most_recent` is a mutable cursor written by `show_session`,
  `set_most_recent` and `resolve_or_create`. Creating without showing strands
  the cursor, which is how a closed-widget provider switch left a session
  reachable only through `select_session`.
- `_previous_most_recent` shadows `_most_recent`. `list()` emits those two
  sessions first, then the remaining sessions by ascending key; it is not a
  complete recency history. Repointing before the incoming widget's first `show`
  preserves the displaced session as the size donor.
- The hidden chat float is `relative = "editor"`, so it attaches to the current
  tabpage and lands in the survivor after `:tabclose`. It is `hide = true` and
  `focusable = false`, so window-counting assertions must filter on both.
- Registry keys and tabpage handles are both integers and no longer
  interchangeable. Code conflating them looks correct and behaves wrongly.

## Rejected / superseded alternatives

| Option                                                           | Reason rejected                                                                                                                                                                            |
| ---------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| Tabpage-keyed registry with `TabClosed` destroy (prior decision) | One conversation per tab, `:tabclose` destroyed a generating session with its provider state, and sessions could never be reopened elsewhere.                                              |
| Store the tabpage on the session or widget                       | A stored handle diverges from reality the moment a widget is hidden, moved, or its tab closes. `get_visible_tab_id()` cannot go stale.                                                     |
| Keep `vim.t` for diff and header state                           | Nested mutation failed to persist. The remembered session key is the only tab-local value.                                                                                                 |
| Weak-valued `sessions` table                                     | Once `cancel_session` drops the subscriber the registry is the only strong reference, so a wanted background session would be collected.                                                   |
| Resolve toggle through global recency                            | An empty tab could take another tab's visible chat.                                                                                                                                        |
| Automatic source replacement for restore or `/new`               | A successful target destroyed a live source without an explicit lifecycle choice.                                                                                                          |
| Reuse widget, buffers or `config_options` on provider switch     | Providers declare different options; inherited state can be invalid.                                                                                                                       |
| Reuse a `SessionManager` for `session/new` or `session/load`     | Reset paths retain manager-owned UI and state.                                                                                                                                             |
| Destroy the source before its replacement is ready               | Startup can fail, losing the working conversation and size donor.                                                                                                                          |
| Create a placeholder manager to resolve a provider client        | Opening the picker would allocate UI and an ACP conversation.                                                                                                                              |
| Require a session title during create, load, or provider switch  | ACP does not require it; titles are optional local metadata.                                                                                                                               |
| Cycle sessions in `list()` order                                 | `list()` is recency-ordered and `show_session` rewrites it, so each press reorders the sequence being traversed and `prev` stops inverting `next`.                                         |
| Capture the size donor in `show_session` before repointing       | `resolve_or_create` repoints one call earlier, so the guard would duplicate there and at every future write site. Recording the displaced session fixes all paths at the cursor.           |
| Fetch session titles from `session/list`                         | No ACP title on `session/new`, `session/load`, or any `SessionUpdate`. Reconciling costs a round trip per provider before the picker renders.                                              |
| Rely only on per-handler liveness guards                         | Every new handler could forget. `ACPClient:__with_subscriber` provides the central notification gate; handler and scheduled-callback guards remain required at their own async boundaries. |

## Changelog

| Date       | Change                                                                                       |
| ---------- | -------------------------------------------------------------------------------------------- |
| 2026-07-25 | Initial decision: ownership keyed by session, placement derived from the widget.             |
| 2026-07-30 | Clarified that the buffer-name key suffix is published per header render, not retroactively. |
| 2026-08-09 | Replaced additive restore with atomic one-shot session replacement.                          |
| 2026-08-21 | Made restore and `/new` ask for source lifecycle and require explicit destruction.           |
| 2026-12-15 | Scoped chat commands to the current tab by default and guarded implicit destruction.         |

## Sources

- `:help vim.wo`, `:help local-options` — window-local option scoping.
- `$VIMRUNTIME/doc/vimfn.txt`, `bufwinid()` — "Only deals with the current
  tabpage".

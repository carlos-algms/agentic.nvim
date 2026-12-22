# agentic.nvim glossary

Terms that are overloaded, ambiguous, or specific to this project. Not a spec.
Implementation details belong in routed rules reached through root `AGENTS.md`,
and decisions belong in `docs/adr/`.

## Process and protocol

**Provider**: External CLI tool spawned as a subprocess (for example
`claude-agent-acp`, `gemini`, `codex-acp`). Speaks ACP over stdio. _Avoid_:
backend, server, model, bare agent.

**ACP (Agent Client Protocol)**: Newline-delimited JSON-RPC protocol used to
talk to a Provider.

**AgentInstance**: Factory and cache for the single shared ACPClient per
Provider name. Gives every ACP Session on that Provider one subprocess.
_Avoid_: agent, client.

**ACPClient**: Lua object that owns one Provider subprocess and one
ACPTransport and routes protocol traffic. One per Provider name, cached by
AgentInstance.

**ACPTransport**: Stdio framing layer below ACPClient. Splits JSON-RPC
messages by newlines.

**Subscriber**: Per-session handler set on ACPClient. In practice the
SessionManager for that ACP Session. _Avoid_: listener, consumer.

## Sessions

**ACP Session**: Protocol-level session id from the Provider via `session/new`.
One shared ACPClient can hold many; the plugin activates one per SessionManager.
_Avoid_: bare "session" for protocol traffic.

**SessionManager**: Lua orchestrator for one conversation. Owns the ChatWidget,
chat UI state, and active ACP Session id on a shared ACPClient. One conversation
for its whole lifetime; another conversation needs another SessionManager. The
isolation unit. _Avoid_: "the session".

**SessionStarter**: One-shot ACP session startup attempt for `session/new` or
`session/load`. Owned by SessionRegistry; handles cancellation and late
responses; SessionManager does not depend on it.

**Session key**: Integer SessionRegistry key, assigned at creation and stable
for the SessionManager lifetime. The only stable session identity; published in
every hook payload. _Avoid_: keying anything off a Tabpage.

**Session title**: Optional local navigation metadata on ChatHistory, shown in
session-picker entries and never sent to the Provider. _Avoid_: bare "title".

**SessionRegistry**: Module-level singleton mapping Session key to
SessionManager; owns session registration, placement, replacement, and the
resolution entry points. See ADR 0008.

**SessionRestore**: Restores a Provider session selected by the user. Lists
Provider sessions, reuses the new-session lifecycle choice, and delegates target
startup to SessionRegistry.

**Multiple sessions**: Several independent SessionManagers sharing one
AgentInstance per Provider. _Avoid_: multiple agents.

**Background session**: SessionManager whose ChatWidget is visible in no
Tabpage (`get_visible_tab_id()` is nil). Keeps its ACP Session, receives
`session/update`, and keeps generating. _Avoid_: closed session.

## Tabpage and lifecycle

**Tabpage**: The Neovim tab. A placement, not an owner: at most one ChatWidget
is visible in a Tabpage, and at most one Tabpage shows a given ChatWidget.
Derived live from `ChatWidget:get_visible_tab_id()` and never stored. _Avoid_:
"tab".

**Hide**: Close a ChatWidget's windows while the SessionManager, its ACP
Session, and generation stay alive. Produces a Background session. Reversible.
_Avoid_: close, destroy. Public `Agentic.close` and the `q` keymap perform
Hide.

**Destroy**: Remove a SessionManager from SessionRegistry, cancel its ACP
Session, delete its ChatWidget buffers. Irreversible. _Avoid_: close; Hide is
not a step toward Destroy.

**Close**: Ambiguous old name for Hide and Destroy. Name the specific verb;
`Agentic.close` keeps its public name for compatibility but performs Hide, as
does the `q` keymap.

**Evict**: Hide whichever ChatWidget occupies a Tabpage so another can take it.
The displaced SessionManager keeps running as a Background session. _Avoid_:
replace, swap out.

**Replace**: Swap the current SessionManager for a distinct target one, new or
existing. Default lifecycle destroys the source; restore can retain it, making
placement an Evict. Distinct from Evict.

## UI surface

**ChatWidget**: UI container for one SessionManager, created and owned by it.
Owns its buffers, panel windows, and autocmds; reachable from any of its buffer
numbers via WidgetRegistry.

**ChatWidget buffers**: The six buffers on `ChatWidget.buf_nrs`: `chat`,
`input`, `files`, `code`, `diagnostics`, `todos`. "chat buffer" means
`buf_nrs.chat`; "widget buffer" means any of the six.

**WidgetLayout**: Geometry and window management for ChatWidget. Opens, closes,
and resizes panels.

**Hidden chat float**: Internal floating window holding the chat buffer while
ChatWidget is hidden. Preserves fold-state snapshots across hide and show. Not
user-reachable. See ADR 0001.

**BufferGuard**: Redirects foreign buffers out of ChatWidget windows into a
non-widget window in the Tabpage the owning widget is visible in.

**WidgetRegistry**: Module-level map from widget buffer number to owning
ChatWidget.

**WindowDecoration**: Winbar text and buffer names for widget windows.

**MessageWriter**: Owns the chat buffer content for one ChatWidget: message
chunks, Tool Call Blocks, and status rows.

**ChatHistory**: Accumulates messages for persistence. Separate from on-screen
buffer state.

**TodoList**: Per-ChatWidget renderer for Plan events, with its own buffer
separate from the chat buffer. _Avoid_: bare "todos" for the protocol event;
that is Plan.

**FileList**: Per-ChatWidget holder for files attached to the prompt. Renders
into the widget header.

**CodeSelection**: Per-ChatWidget holder for code ranges attached to the prompt
(`agentic.Selection[]`). Sibling of FileList.

**DiffPreview**: Inline or split preview of the first path group in the target
file buffer, or in a suggestion buffer for new files; never the chat buffer.
Every diff from the tool call still renders in the chat Tool Call Block.
Distinct from ToolCallDiff (in chat).

**Focus**: Bare "focus" means Neovim window focus. "Permission focus" or
"focused block" means PermissionManager's notion: which Tool Call Block has
buttons active and digit keymaps bound.

## Tool calls

**Tool Call**: Provider-initiated action (file edit, bash, search, and so on)
via `session/update` with `sessionUpdate = "tool_call"`. Three phases: initial,
update(s), terminal. Its `title` is the Tool Call Block display label, required
by ACP, unrelated to Session title.

**Tool Call Block**: Rendered representation of a Tool Call in the chat buffer.
Header + top pad + body + bottom pad + permission rows + status row. _Avoid_:
"tool call" when discussing rendering. The last row is the status row; avoid
"status footer" and "row N".

**ToolCallFold**: Manual fold over a Tool Call Block's body. See ADR 0001.

**Tracker**: Internal `MessageWriter` local-variable name (`tracker.diffs`,
`tracker.permission`). Not a domain concept; do not introduce it in docs.

**ToolCallDiff**: Diff extracted from a Tool Call and rendered inside the chat
buffer's Tool Call Block. A Tool Call can carry several, each with its own
`path`; a nil path falls back to the block's `file_path`.

**ToolBlockBorder**: `╭ │ ╰` fence glyphs around each Tool Call Block. See ADR 0002.

**DiffHighlighter**: Line and word highlighting for diffs rendered in the chat
buffer.

## Permissions and chunks

**Permission Request**: Provider-initiated `session/request_permission` event
tied to a specific Tool Call id. May carry one or more diffs.

**PermissionManager**: Per-SessionManager owner of pending Permission Requests
and focus state. Renders permission buttons inside the focused Tool Call Block.
See ADR 0003.

**Agent message chunk**: Streaming chunk of the Provider's primary response
(`agent_message_chunk`). Attributed to the `agent` sender.

**Agent thought chunk**: Streaming chunk of the Provider's internal reasoning
(`agent_thought_chunk`). Attributed to the `agent` sender.

**User message chunk**: Echoed user input from the Provider. Attributed to the
`user` sender.

**Plan**: Provider-emitted todo list rendered by TodoList. No sender header.

## Provider features

**AgentConfigOptions**: Per-SessionManager owner of Provider-side toggles: mode,
model, and thought level. Handles unified `configOptions` and legacy
`modes`/`models`.

**AgentModes / AgentModels**: Legacy holders inside AgentConfigOptions for
Providers that send `modes`/`models` instead of unified `configOptions`.

**SlashCommands**: Per-session input-buffer completion for Provider slash
commands. `/new` is handled locally; every other command is sent to the
Provider.

## Hooks and reconnect

**Hooks**: User-registerable callbacks under `Config.hooks` for session
lifecycle events. Payloads carry the Session key. `before_first_prompt` returns
text synchronously for the first prompt; the other six hooks are fire-and-forget
notifications. See `lua/agentic/utils/AGENTS.md` for dispatch rules and
`README.md` Event Hooks for payloads.

**Reconnect**: Per-Provider recovery after the Provider process exits, disabled
by default and configured through `ACPProviderConfig.reconnect`. See skill
`agentic-acp-protocol-flow`, reference `references/client-lifecycle.md`.

## Testing

**Integration test**: Spans more than one module or needs real Neovim state
across them; lives in `tests/integration/`. Unit tests sit next to their module
as `*.test.lua`.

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
Provider name. Owns provider-process startup by constructing the client. One
subprocess per provider, multiplexed across ACP Sessions. _Avoid_: agent,
client.

**ACPClient**: Lua object that owns one Provider subprocess and one
ACPTransport. Routes RPC responses and `session/update` notifications. One per
Provider name, cached by AgentInstance.

**ACPTransport**: Stdio framing layer below ACPClient. Splits JSON-RPC by
newlines and preserves partial trailers.

**Subscriber**: Per-`session_id` ClientHandlers table on
`ACPClient.subscribers`. In practice the SessionManager for that ACP Session.
_Avoid_: listener, consumer.

## Sessions

**ACP Session**: Protocol-level session id from the Provider via `session/new`.
One shared ACPClient can hold many; the plugin activates one per SessionManager.
_Avoid_: bare "session" for protocol traffic.

**SessionManager**: Lua orchestrator for one conversation. Owns the ChatWidget
and active ACP Session id; routes `session/update` events to MessageWriter,
PermissionManager, and ChatHistory; receives its ACPClient from its creator. One
conversation for its whole lifetime; another conversation needs another
SessionManager. The isolation unit. _Avoid_: "the session".

**SessionStarter**: Static factory for a one-shot startup attempt. Waits for
the injected ACPClient, sends one `session/new` or `session/load`, owns
cancellation and late-response cleanup. SessionRegistry owns the attempt;
SessionManager does not depend on SessionStarter.

**Session key**: Integer SessionRegistry key, assigned at creation and stable
for the SessionManager lifetime. The only stable session identity; published in
every hook payload. _Avoid_: keying anything off a Tabpage.

**Session title**: Optional local navigation metadata on ChatHistory. Derived
from the first prompt, or seeded by Provider `session/list` on restore. Never
sent to the Provider during `session/new` or `session/load`. Labels
session-picker entries. _Avoid_: bare "title".

**SessionRegistry**: Module-level singleton mapping Session key to
SessionManager; owns manager registration, placement, and replacement. Composes
SessionStarter with the inert manager and owns startup attempts. `show_session`
is the single path that moves a SessionManager into a Tabpage; `replace` owns
transactional replacement. Three in-place re-render sites call `ChatWidget:show`
directly. See ADR 0008.

**SessionRestore**: Resolves the current manager and its injected ACPClient, or
asks AgentInstance directly when no manager exists. Lists provider sessions,
reuses the new-session lifecycle choice, and delegates target startup to
SessionRegistry. Keeping the source evicts it into the background; destroying it
is an explicit choice.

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
Session, delete its ChatWidget buffers. Irreversible. Follows explicit user
intent, rolls back a newly started replacement target, or tears down the source
after a replacement commits when its lifecycle requires destruction. _Avoid_:
close; Hide is not a step toward Destroy.

**Close**: Ambiguous old name for Hide and Destroy. Name the specific verb;
`Agentic.close` keeps its public name for compatibility but performs Hide, as
does the `q` keymap.

**Evict**: Hide whichever ChatWidget occupies a Tabpage so another can take it.
The displaced SessionManager keeps running as a Background session. _Avoid_:
replace, swap out.

**Replace**: Start or select a distinct target SessionManager and keep the
source intact until the target is ready. When the source is visible, show the
target before applying its lifecycle choice so the recorded widget size
transfers without flicker. Default lifecycle destroys the source; restore can
retain it, making placement an Evict. With a hidden source, target placement
does not change: a newly started target stays hidden; an existing claimant
keeps its placement. A new target has a new Session key, ChatWidget, and state
containers. If the requested ACP Session is already owned by another manager on
the same ACPClient, that manager is the target and no second `session/load` is
sent. Transaction rollback destroys only a newly started target. Distinct from
Evict.

## UI surface

**ChatWidget**: UI container for one SessionManager, created and owned by it.
Owns six buffers, panel windows, and autocmds; the SessionManager owns its
MessageWriter. Reachable from any of its buffer numbers via WidgetRegistry.

**ChatWidget buffers**: The six buffers on `ChatWidget.buf_nrs`: `chat`,
`input`, `files`, `code`, `diagnostics`, `todos`. "chat buffer" means
`buf_nrs.chat`; "widget buffer" means any of the six.

**WidgetLayout**: Geometry and window management for ChatWidget. Opens, closes,
and resizes panels; applies `PANEL_WINDOW_OPTS` via `vim.wo[winid][0]`.

**Hidden chat float**: Internal floating window holding the chat buffer while
ChatWidget is hidden. Preserves fold-state snapshots across hide and show. Not
user-reachable. See ADR 0001.

**BufferGuard**: Redirects foreign buffers out of ChatWidget windows into a
non-widget window in the Tabpage the owning widget is visible in. One shared
augroup; owner resolved through WidgetRegistry.

**WidgetRegistry**: Module-level map from widget buffer number to owning
ChatWidget. Buffer numbers are global, so module-level state is correct here.

**WindowDecoration**: Winbar text and buffer names. Header state lives on the
owning ChatWidget (`ChatWidget.headers`), resolved through WidgetRegistry.

**MessageWriter**: Owns the chat buffer content for one ChatWidget. Writes
message chunks, Tool Call Blocks, and status rows. State machine for
sender-header dedup, auto-scroll capture/apply, and thinking-block reuse.

**ChatHistory**: Accumulates messages for persistence. Separate from on-screen
buffer state.

**TodoList**: Per-ChatWidget renderer for Plan events. Owns its buffer in the
widget, separate from the chat buffer. Empty until the first Plan update.
_Avoid_: bare "todos" for the protocol event; that is Plan.

**FileList**: Per-ChatWidget holder for files the user attached to the prompt.
Owns its buffer; renders into the header via `on_change`.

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
Header + top pad + body + bottom pad + permission rows + status row. Position
tracked by a range extmark in `NS_TOOL_BLOCKS`. _Avoid_: "tool call" when
discussing rendering. The last row is the status row; avoid "status footer" and
"row N".

**ToolCallFold**: Manual fold over a Tool Call Block's body, anchored by the pad
lines. See ADR 0001.

**Tracker**: Internal `MessageWriter` local-variable name (`tracker.diffs`,
`tracker.permission`). Not a domain concept; do not introduce it in docs.

**ToolCallDiff**: Diff extracted from a Tool Call and rendered inside the chat
buffer's Tool Call Block. A Tool Call can carry several, each with its own
`path`; a nil path falls back to the block's `file_path`. Latest provider diffs
drive completion hooks; rendered diffs freeze after render until the first
permission update refreshes them.

**ToolBlockBorder**: `╭ │ ╰` glyphs drawn via `statuscolumn` to fence each Tool
Call Block. See ADR 0002.

**DiffHighlighter**: Line and word highlighting for diffs rendered in the chat
buffer.

## Permissions and chunks

**Permission Request**: Provider-initiated `session/request_permission` event
tied to a specific Tool Call id. May carry one or more diffs.

**PermissionManager**: Per-SessionManager owner of pending Permission Requests,
focus state, and per-block keymaps. Renders buttons inside the focused Tool
Call Block. See ADR 0003.

**Agent message chunk**: Streaming chunk of the Provider's primary response
(`agent_message_chunk`). Attributed to the `agent` sender.

**Agent thought chunk**: Streaming chunk of the Provider's internal reasoning
(`agent_thought_chunk`). Attributed to the `agent` sender. Reuses one extmark
in `NS_THINKING` across chunks.

**User message chunk**: Echoed user input from the Provider. Attributed to the
`user` sender.

**Plan**: Provider-emitted todo list rendered by TodoList. No sender header.

## Provider features

**AgentConfigOptions**: Per-SessionManager orchestrator for provider-side
toggles (mode, model, thought level). For `session/new` and `session/load`,
reads `response.configOptions` when present; otherwise reads legacy
`response.modes` and `response.models` independently. No public `init.lua`
entry; selectors open from configurable keymaps (`change_mode`,
`switch_model`, `change_thought_level`).

**AgentModes / AgentModels**: Legacy-path holders inside AgentConfigOptions,
used when a provider sends `modes`/`models` instead of unified `configOptions`.
Same per-session scope.

**SlashCommands**: Per-session input-buffer completion. Command list arrives
via `available_commands_update` and is augmented locally: the plugin filters out
`clear` and auto-injects `/new` if absent. Only `/new` is intercepted on submit;
it uses the shared source-lifecycle choice before `SessionRegistry.replace` for
a fresh manager. Every other slash-prefixed line is sent verbatim to Provider.

## Hooks and reconnect

**Hooks**: User-registerable callbacks under `Config.hooks` (see
`config_default.lua`). Seven hooks. Every payload carries the Session key.
Six notifications fire via `vim.schedule` + `pcall`; return value ignored;
cannot change what is sent to the Provider:

- `on_create_session_response`: fires after `session/new` returns
- `on_prompt_submit`: fires when the user submits a prompt
- `on_response_complete`: fires when the agent finishes a turn
- `on_session_update`: fires for live non-tool-call `session/update`
  notifications; skipped during restore
- `on_file_edit`: fires when a file-mutating Tool Call completes (kinds `edit`,
  `create`, `write`, `delete`, `move`), once per file the Tool Call touched;
  skipped during restore
- `on_request_permission`: fires for each pending Permission Request

`before_first_prompt` is the only value-returning hook. It runs synchronously
while the first prompt is built via `Hooks.invoke_sync`; its string appends
after environment info. A slow hook delays that prompt; a raise or non-string
return is reported and the prompt goes out unchanged.

**Reconnect**: Per-`ACPProviderConfig.reconnect` flag. Default false. Max 3
attempts at 2s backoff. Fires on provider process exit. No provider enables it
by default.

## Testing

**Integration test**: Spans more than one module or needs real Neovim state
across them; lives in `tests/integration/`. Unit tests sit next to their module
as `*.test.lua`.

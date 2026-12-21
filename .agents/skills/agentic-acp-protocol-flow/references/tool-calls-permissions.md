# Tool Calls and Permission Flow

## Session update routing

Routing is two-layered. `ACPClient:__handle_session_update` (acp_client.lua)
handles only tool-call updates directly; every other value is forwarded verbatim
to `subscriber.on_session_update(update)`. `SessionManager:_on_session_update`
(session_manager.lua) is that subscriber and dispatches by `sessionUpdate` value
to the UI.

Layer 1 - `ACPClient:__handle_session_update`:

| `sessionUpdate` value | Routed to                                            |
| --------------------- | ---------------------------------------------------- |
| `"tool_call"`         | `__handle_tool_call` -> `on_tool_call`               |
| `"tool_call_update"`  | `__handle_tool_call_update` -> `on_tool_call_update` |
| any other value       | `subscriber.on_session_update(update)`               |

Layer 2 - `SessionManager:_on_session_update`:

| `sessionUpdate` value   | Routed to                                |
| ----------------------- | ---------------------------------------- |
| `"agent_message_chunk"` | `MessageWriter:write_message_chunk()`    |
| `"agent_thought_chunk"` | `MessageWriter:write_message_chunk()`    |
| `"user_message_chunk"`  | `MessageWriter`                          |
| `"plan"`                | `TodoList:render(update.entries)`        |
| other update types      | handled per type (commands, modes, etc.) |

`request_permission` is NOT a `sessionUpdate` value. It is the JSON-RPC method
`session/request_permission`, handled separately by
`ACPClient:__handle_request_permission` -> `subscriber.on_request_permission`.

## Tool-call lifecycle

Phase 1: initial `tool_call`

- `ACPClient.__build_tool_call_message` builds a `ToolCallBlock`.
- Subscriber receives `on_tool_call(block)`.
- `MessageWriter:write_tool_call_block(block)` renders header, body/diff,
  extmark anchor, status, and block state.

Phase 2: `tool_call_update`

- Updates are partial; omitted fields keep prior values. Scalars merge, while
  `content` and `locations` replace their whole collections when present.
- Body chunks with changed text are appended with separators.
- Block position comes from range extmarks.
- After a diff renders, later ordinary updates refresh only header/status.

Phase 3: terminal update

- Status becomes `completed` or `failed`.
- Failed status removes pending permission requests.

## Design rules

- Provider collections replace wholesale when present, including an empty list;
  omitted fields keep the previous latest value. Never deep-merge provider list
  fields. Treat diff paths, `raw_file_path` (`rawInput` target), and
  `file_paths` (`locations`) as independent provenance and union their distinct
  absolute paths for hooks. Retarget per-file diff paths only for a single-file
  call. Replace stale `raw_file_path` only when an authoritative target changes
  and the raw path is not among incoming targets; an explicit content diff path
  takes precedence over a different raw path. Tests:
  `lua/agentic/acp/acp_client.test.lua::"emits empty location paths when locations is explicitly empty"`,
  `lua/agentic/acp/acp_client.test.lua::"keeps rawInput target when explicit diffs target the same path"`,
  `lua/agentic/acp/acp_client.test.lua::"drops rawInput target when explicit diffs target another path"`,
  `lua/agentic/ui/message_writer.test.lua::"replaces latest diffs with an explicit empty list"`,
  `lua/agentic/ui/message_writer.test.lua::"preserves per-file diff paths on a multi-file location-only update"`,
  and
  `lua/agentic/ui/message_writer.test.lua::"abandons raw target when a location update retargets a single-file edit"`.
- Keep frozen rendered diffs separate from latest provider fields read by side
  effects: hooks, history, and cleanup. Keep resolved latest paths separate from
  the diff list so an explicit clear still notifies every prior file. History
  stores latest provider diffs and file path for handoff replay. Replay
  preserves supplied latest metadata and rendered fields, clears inherited hook
  paths, and never dispatches inherited hooks; the first live update reusing an
  ID drops inherited hook metadata. Tests:
  `lua/agentic/ui/message_writer.test.lua::"keeps latest provider data when an update omits it"`,
  `lua/agentic/ui/message_writer.test.lua::"keeps supplied latest metadata and rendered fields on replay"`,
  `lua/agentic/ui/message_writer.test.lua::"drops replayed hook metadata when a live update reuses the id"`,
  and
  `lua/agentic/session_manager.test.lua::"notifies all latest paths when completion clears diffs"`.
- Fire side effects once per tool call and path across repeated terminal
  updates. On completion, capture session identity and the bound loaded buffer
  before `vim.schedule`; inside the callback revalidate that same handle and
  path binding, pass `nil` if it no longer holds, and never resolve a
  replacement buffer loaded later at the same path. Record delivery before the
  callback runs; the hook owns retry. A path delivered with `bufnr = nil` is
  still recorded and is not redelivered. Tests:
  `lua/agentic/session_manager.test.lua::"invokes on_file_edit once per path across repeated completions"`,
  `lua/agentic/session_manager.test.lua::"invokes on_file_edit for the same path in separate tool calls"`,
  `lua/agentic/session_manager.test.lua::"revalidates hook buffer binding when the callback runs"`,
  `lua/agentic/session_manager.test.lua::"does not resolve a buffer loaded after completion"`,
  and
  `lua/agentic/session_manager.test.lua::"captures session identity before the queued hook runs"`.
- Providers can send diffs for several paths in one tool call or permission
  request, but are assumed to send one path per edit in practice. Preview only
  the first path group (first file in provider diff order, same-file diffs
  combined) in both inline and split layouts; render every diff in the chat
  Tool Call Block. Showing every file in the editor preview is rejected because
  extra files add split window pairs or overwrite the single inline preview
  buffer. Revisit this tradeoff if providers start sending several paths per
  edit. Tests:
  `lua/agentic/ui/diff_coordinator.test.lua::"merges same-file diffs for the first path only"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"previews only the first file's diffs in split layout"`,
  and
  `lua/agentic/ui/diff_coordinator.test.lua::"renders every diff from one permission request in inline layout"`.
- Preview ownership, failure outcomes, and suggestion cleanup are specified in
  `lua/agentic/ui/AGENTS.md`.
- Body accumulates across changed body updates.
- Range extmark in `NS_TOOL_BLOCKS` is the block position source of truth.

## Permission flow

- `session/request_permission` is normalized into a tool-call update.
- The first permission update refreshes rendered diffs from the effective latest
  state so files added or changed by an earlier ordinary update appear in chat,
  even when the request omits diffs. Ordinary updates keep rendered diffs
  frozen. Tests:
  `lua/agentic/ui/message_writer.test.lua::"refreshes rendered diffs for the first permission scope"`,
  `lua/agentic/ui/message_writer.test.lua::"refreshes permission scope from retained latest diffs when update omits them"`,
  and
  `lua/agentic/session_manager.test.lua::"marks first permission updates for rendered scope refresh"`.
- Duplicate permission requests for a pending tool call stop before hooks,
  preview show, or callback clear. ACP sends the permission tool-call update
  before `on_request_permission`; skip that update before rendering when the
  call is already pending. On rejection, restore the snapshot captured from
  updates that arrived while the request was pending so cancelled metadata
  cannot reach hooks or handoff; the pending original keeps its displayed path
  and split. Tests:
  `lua/agentic/session_manager.test.lua::"rejects duplicate permission requests without touching the preview"`,
  `lua/agentic/session_manager.test.lua::"restores provider state when rejecting duplicate permission metadata"`,
  `lua/agentic/session_manager.test.lua::"skips duplicate permission updates before rendering"`,
  and
  `lua/agentic/acp/acp_client.test.lua::"marks permission tool-call updates as permission-origin"`.
- An empty replacement on an existing nonempty file stays a deletion preview;
  a genuinely empty or nonexistent target is a no-op.
- Missing Tool Call Block requests route through first render.
- Missing fields default to `other(Pending)` and `pending`.
- Permission rejection classification uses the selected option's `kind`
  (`reject_once`/`reject_always`), never the option ID. Regression:
  `lua/agentic/session_manager.test.lua::"classifies rejection by option kind, not option id"`.
- `PermissionManager:add_request` stores pending requests by `tool_call_id` and
  preserves insertion order.
- Focus tracks the oldest pending request; new arrivals do not steal focus.
- Digit keys dispatch the focused block option.
- Cycle keys switch pending-block focus.
- Resolving a permission clears the diff preview and advances to the next
  pending request.

Regression:

- `lua/agentic/ui/message_writer.test.lua::"defaults missing initial tool call fields before render"`

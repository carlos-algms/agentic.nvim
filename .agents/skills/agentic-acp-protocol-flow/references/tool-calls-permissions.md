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
  fields. `locations` fills `file_paths`; an explicit content diff path takes
  precedence over a different `rawInput` file path. When diffs are empty,
  resolved hook paths include the scalar `file_path` before `file_paths`, so a
  `rawInput` target survives a different `locations` list. Tests:
  `lua/agentic/acp/acp_client.test.lua::"emits empty location paths when locations is explicitly empty"`,
  `lua/agentic/acp/acp_client.test.lua::"keeps rawInput file_path and location paths"`,
  `lua/agentic/acp/acp_client.test.lua::"keeps explicit diff path over rawInput file_path"`,
  `lua/agentic/ui/message_writer.test.lua::"keeps the scalar path alongside different locations"`,
  `lua/agentic/ui/tool_call_diff.test.lua::"keeps the scalar path alongside locations without diffs"`,
  and
  `lua/agentic/ui/message_writer.test.lua::"replaces latest diffs with an explicit empty list"`.
- Keep frozen rendered diffs separate from latest provider fields read by side
  effects: hooks, history, and cleanup. Latest resolved paths keep prior files
  when a clear omits paths. History stores latest provider diffs and file path
  for handoff replay. Tests:
  `lua/agentic/ui/message_writer.test.lua::"keeps latest provider data when an update omits it"`,
  `lua/agentic/ui/message_writer.test.lua::"keeps all latest paths when a clear omits paths"`,
  and
  `lua/agentic/ui/message_writer.test.lua::"keeps supplied latest metadata and rendered fields on replay"`.
- Fire side effects once per tool call and path across repeated terminal
  updates. Tests:
  `lua/agentic/session_manager.test.lua::"invokes on_file_edit once per path across repeated completions"`
  and
  `lua/agentic/session_manager.test.lua::"invokes on_file_edit for the same path in separate tool calls"`.
- Providers can send diffs for several paths in one tool call or permission
  request. Preview only the first path group (first file in provider diff
  order, same-file diffs combined) in both layouts; render every diff in the
  chat Tool Call Block. Extra files would open more split window pairs or
  overwrite the single inline preview buffer. Tests:
  `lua/agentic/ui/diff_coordinator.test.lua::"merges same-file diffs for the first path only"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"previews only the first file's diffs in split layout"`,
  and
  `lua/agentic/ui/diff_coordinator.test.lua::"renders every diff from one permission request in inline layout"`.
- Preview composition, ownership, and suggestion cleanup are specified in
  `lua/agentic/ui/AGENTS.md`.
- Body accumulates across changed body updates.
- Range extmark in `NS_TOOL_BLOCKS` is the block position source of truth.

## Permission flow

- `session/request_permission` is normalized into a tool-call update.
- A permission update refreshes rendered diffs from the latest state so files
  added or changed by an earlier ordinary update appear in chat, even when the
  request omits diffs. Ordinary updates keep rendered diffs frozen. Tests:
  `lua/agentic/ui/message_writer.test.lua::"refreshes rendered diffs for the first permission scope"`,
  `lua/agentic/ui/message_writer.test.lua::"refreshes permission scope from retained latest diffs when update omits them"`,
  and
  `lua/agentic/session_manager.test.lua::"marks first permission updates for rendered scope refresh"`.
- Missing Tool Call Block requests route through first render.
- Missing fields default to `other(Pending)` and `pending`.
- Permission rejection classification uses the selected option's `kind`
  (`reject_once`/`reject_always`), never the option ID. Regression:
  `lua/agentic/session_manager.test.lua::"classifies rejection by option kind, not option id"`.
- `PermissionManager:add_request` stores pending requests by `tool_call_id` and
  preserves insertion order.
- A pending duplicate permission request is ignored before block, history, or
  latest-metadata updates and cancelled without showing its preview or
  refreshing rendered chat diffs, so the original preview, chat diff, and
  completion-hook paths stay unchanged. Tests:
  `lua/agentic/session_manager.test.lua::"does not clear the original preview for a duplicate request"`,
  `lua/agentic/session_manager.test.lua::"ignores duplicate permission updates for a pending tool call"`,
  and
  `lua/agentic/session_manager.test.lua::"does not send cancelled duplicate paths to on_file_edit"`.
- Focus tracks the oldest pending request; new arrivals do not steal focus.
- Digit keys dispatch the focused block option.
- Cycle keys switch pending-block focus.
- Resolving a permission clears the diff preview and advances to the next
  pending request.

Regression:

- `lua/agentic/ui/message_writer.test.lua::"defaults missing initial tool call fields before render"`

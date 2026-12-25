# Tool Calls and Permission Flow

## Session update routing

Routing has two layers. `ACPClient:__handle_session_update` handles only
tool-call updates directly; every other value is forwarded verbatim to
`subscriber.on_session_update(update)`. `SessionManager:_on_session_update`
dispatches by `sessionUpdate` value to the UI.

Layer 1: `ACPClient:__handle_session_update`:

| `sessionUpdate` value | Routed to                                            |
| --------------------- | ---------------------------------------------------- |
| `"tool_call"`         | `__handle_tool_call` -> `on_tool_call`               |
| `"tool_call_update"`  | `__handle_tool_call_update` -> `on_tool_call_update` |
| any other value       | `subscriber.on_session_update(update)`               |

Layer 2: `SessionManager:_on_session_update`:

| `sessionUpdate` value   | Routed to                             |
| ----------------------- | ------------------------------------- |
| `"agent_message_chunk"` | `MessageWriter:write_message_chunk()` |
| `"agent_thought_chunk"` | `MessageWriter:write_message_chunk()` |
| `"user_message_chunk"`  | `MessageWriter`                       |
| `"plan"`                | `TodoList:render(update.entries)`     |
| other update types      | handled per type (commands, modes)    |

`request_permission` is not a `sessionUpdate` value. It is the JSON-RPC method
`session/request_permission`, handled by
`ACPClient:__handle_request_permission` -> `subscriber.on_request_permission`.

## Tool-call lifecycle

1. Initial `tool_call`: `ACPClient.__build_tool_call_message` builds a
   `ToolCallBlock`; subscriber receives `on_tool_call(block)`;
   `MessageWriter:write_tool_call_block(block)` renders header, body/diff,
   extmark anchor, status, and block state.
2. `tool_call_update`: updates are partial; omitted fields keep prior values.
   Scalars merge, while `content` and `locations` replace their whole
   collections when present. Append body chunks with changed text using
   separators; read block position from range extmarks; after a diff renders,
   ordinary updates refresh only header and status.
3. Terminal update: set status to `completed` or `failed`; terminal status
   removes pending permission requests.

## Design rules

- Provider collections replace wholesale when present, including an empty list.
  Omitted fields keep the previous latest value. Never deep-merge provider list
  fields.
- `locations` fills `file_paths`. An explicit content diff path takes precedence
  over a different `rawInput` file path. When diffs are empty, resolved hook
  paths include the scalar `file_path` before `file_paths`, so a `rawInput`
  target survives a different `locations` list. Union diff paths and location
  paths for side effects.
- Keep frozen rendered diffs separate from latest provider fields read by side
  effects: hooks, history, and cleanup. Latest resolved paths keep prior files
  when a clear omits paths. History stores latest provider diffs and file path
  for handoff replay.
- Side effects read latest provider state, not frozen data. Clean up only the
  path each call displayed on terminal cleanup. Completion cleans and failure
  discards only a suggestion whose path it displayed and that still belongs to
  that tool call; never fall back to the Tool Call Block's provider paths.
  Completion hooks are idempotent per tool call and path across repeated terminal
  updates.
- Preview selection, composition, ownership, and suggestion cleanup: skill
  `agentic-ui-widget-lifecycle`, reference `references/diff-preview.md`.
- Body accumulates across changed body updates.
- Range extmark in `NS_TOOL_BLOCKS` is the block position source of truth.

## Permission flow

- Normalize `session/request_permission` into a tool-call update.
- A permission update refreshes rendered diffs from the latest provider state,
  including when the request omits diffs. Ordinary updates keep rendered diffs
  frozen.
- Route requests missing a Tool Call Block through first render.
- Default missing fields to `other(Pending)` and `pending`.
- Classify rejection by the selected option's `kind` (`reject_once` /
  `reject_always`). Fall back to matching option IDs only when
  `request.options` is missing or the selected option is unmatched.
- Store pending requests in `PermissionManager:add_request` by `tool_call_id`,
  preserving insertion order.
- Ignore a pending duplicate permission request before block, history, or
  latest-metadata updates. Cancel it without showing its preview or refreshing
  rendered chat diffs. Keep the original preview, chat diff, and completion-hook
  paths unchanged.
- Focus the oldest pending request; new arrivals do not steal focus.
- Dispatch the focused block option on digit keys.
- Switch pending-block focus on cycle keys.
- Clear the diff preview on resolve and advance to the next pending request.

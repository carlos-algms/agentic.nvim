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
   extmark anchor, status, and tracker state.
2. `tool_call_update`: updates are partial and contain only changed fields.
   `MessageWriter:update_tool_call_block(partial)` merges onto the tracker with
   `tbl_deep_extend`; append changed body chunks with separators; read block
   position from range extmarks; if a diff already rendered, refresh only header
   and status.
3. Terminal update: set status to `completed` or `failed`; failed status removes
   pending permission requests.

Design rules:

- Updates are partial.
- Diffs are immutable after first render.
- Body accumulates across changed body updates.
- Range extmark in `NS_TOOL_BLOCKS` is the block position source of truth.

## Permission flow

- Normalize `session/request_permission` into a tool-call update.
- Route missing tracker requests through first render.
- Default missing fields to `other(Pending)` and `pending`.
- Store pending requests in `PermissionManager:add_request` by `tool_call_id`,
  preserving insertion order.
- Focus the oldest pending request; new arrivals do not steal focus.
- Dispatch the focused block option on digit keys.
- Switch pending-block focus on cycle keys.
- Clear the diff preview on resolve and advance to the next pending request.

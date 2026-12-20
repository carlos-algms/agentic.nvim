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
  extmark anchor, status, and tracker state.

Phase 2: `tool_call_update`

- Updates are partial; omitted fields keep prior values. `content` and
  `locations` replace their whole collections when present.
- `MessageWriter:update_tool_call_block(partial)` merges onto the tracker with
  `tbl_deep_extend`.
- Body chunks with changed text are appended with separators.
- Block position comes from range extmarks.
- If a diff already rendered, only header and status refresh.

Phase 3: terminal update

- Status becomes `completed` or `failed`.
- Failed status removes pending permission requests.

## Design rules

- Updates patch scalar fields but replace `content` and `locations`
  collections wholesale. Presence, not length, decides replacement: a present
  empty `locations` emits `file_paths = {}` and clears location-derived state;
  omitted keeps prior. Keep every path from `locations` in `file_paths`; never
  reduce the collection to its first entry when hooks need all touched files.
  Merge diff paths, rawInput target, and location paths for hooks; retarget
  per-file diff paths only when the call is unambiguously single-file. Keep
  `raw_file_path` as independent provenance even when a content diff also sets
  `file_path`, and retain it when an explicit empty locations list clears
  locations. A single-file location retarget abandons the stale raw target; a
  replacement diff plus locations abandons raw only on an actual target change
  and when raw is not among incoming targets; repeating the same target
  preserves raw provenance. When explicit content diffs target a path different
  from rawInput file_path, keep the explicit diff target as the mutation and
  drop raw; with no explicit diff target or a matching one, keep raw. Tests:
  `lua/agentic/acp/acp_client.test.lua::"emits empty location paths when locations is explicitly empty"`,
  `::"keeps all location paths for hooks"`,
  `::"keeps rawInput target independent of locations"`,
  `lua/agentic/ui/message_writer.test.lua::"keeps rawInput target independent of diff and locations"`,
  `::"keeps raw target when a location update repeats the diff path"`,
  `::"preserves raw target when a diff update repeats the same target"`,
  `::"abandons raw target when a location update retargets a single-file edit"`,
  `::"abandons raw target when replacement diffs move to a new location"`,
  `lua/agentic/acp/acp_client.test.lua::"drops rawInput target when explicit diffs target another path"`,
  `lua/agentic/ui/message_writer.test.lua::"preserves per-file diff paths on a multi-file location-only update"`,
  `lua/agentic/ui/tool_call_diff.test.lua::"merges location paths with diff paths without duplicates"`,
  and
  `lua/agentic/ui/message_writer.test.lua::"preserves diff paths when an explicit empty location list clears locations"`.
- Normalize collection replacement explicitly: present `content` with no diff
  blocks emits an empty diff list; omitted `content` emits no diff field. Empty
  lists still allow independent `rawInput` diff and body fallbacks; structured
  diffs take precedence over `rawInput`. Never deep-merge provider list fields.
- Keep UI render snapshots separate from latest provider state. Side-effect
  consumers (hooks, completion) read the latest state, not the frozen render
  snapshot. Keep resolved latest paths separately from the diff list so an
  explicit clear without replacement paths still notifies every prior file.
  Permission previews and hooks read latest provider state, not the frozen
  render snapshot; a location-only update retargets latest diffs and paths.
  History records use latest provider data for their rendered fields so
  provider handoff replays the final state; replay itself preserves supplied
  latest metadata, renders supplied rendered fields, and must not dispatch
  inherited hooks. Replayed trackers keep rendered data for display, drop
  inherited hook metadata on the first live update reusing the id, and never
  fall back to historical rendered diffs or paths on later updates. Provider
  handoff strips latest provider hook fields from copied tool calls. Completion
  hooks fire once per tool call and path across
  repeated terminal updates; permission-resolution cleanup clears the preview
  instance actually displayed, not the latest or rendered path. Failed calls
  discard every owned suggestion rather than promoting it to a real file.
  Regressions:
  `lua/agentic/acp/acp_client.test.lua::"emits empty diffs when content replaces diffs with none"`,
  `lua/agentic/acp/acp_client.test.lua::"uses rawInput diff when content has no diff entries"`,
  `lua/agentic/acp/acp_client.test.lua::"uses rawInput body when content has no diffs"`,
  `lua/agentic/acp/acp_client.test.lua::"keeps all location paths for hooks"`,
  `lua/agentic/ui/message_writer.test.lua::"replaces latest diffs with an explicit empty list"`,
  `::"retargets latest paths on a location-only update"`,
  `::"resolves all location paths when diffs are absent"`,
  `::"keeps all latest paths when a clear omits paths"`,
  `::"keeps supplied latest metadata and rendered fields on replay"`,
  `::"drops replayed hook metadata when a live update reuses the id"`,
  `::"does not restore historical path after a later live update"`,
  `lua/agentic/session_manager.test.lua::"notifies all latest paths when completion clears diffs"`,
  `lua/agentic/session_manager.test.lua::"stores latest provider diffs in history for replay"`,
  `lua/agentic/provider_switcher.test.lua::"strips inherited hook state from copied tool calls"`,
  `lua/agentic/session_manager.test.lua::"invokes on_file_edit once per path across repeated completions"`,
  `lua/agentic/session_manager.test.lua::"does not resolve a buffer loaded after completion"`,
  `lua/agentic/ui/diff_coordinator.test.lua::"clears the displayed path after later updates retarget the preview"`,
  and `lua/agentic/session_manager.test.lua::"prefers latest update diffs for on_file_edit"`.
- Deferred `on_file_edit` payloads capture the bound loaded buffer at completion
  and only revalidate that handle and path binding inside the scheduled
  callback. They never look up a replacement buffer loaded later at the same
  path; such a payload carries `bufnr = nil`. Regression:
  `lua/agentic/session_manager.test.lua::"does not resolve a buffer loaded after completion"`.
- Body accumulates across changed body updates.
- Range extmark in `NS_TOOL_BLOCKS` is the block position source of truth.

## Permission flow

- `session/request_permission` is normalized into a tool-call update.
- Duplicate permission requests for a pending tool call are rejected before
  hooks, preview show, or duplicate-callback clear. ACP marks the tool-call
  update sent before `on_request_permission`; SessionManager skips it before
  rendering when the call is already pending, then rejection restores the
  pre-update provider snapshot (rendered and latest diffs/file paths, raw
  target, collections, and chat-history record) so cancelled metadata cannot
  paint rows, add hook paths, or survive handoff; the pending original keeps
  its displayed path and split. Regressions:
  `lua/agentic/session_manager.test.lua::"rejects duplicate permission requests without touching the preview"`,
  `lua/agentic/session_manager.test.lua::"restores provider state when rejecting duplicate permission metadata"`,
  `lua/agentic/session_manager.test.lua::"skips duplicate permission updates before rendering"`,
  and
  `lua/agentic/acp/acp_client.test.lua::"marks permission tool-call updates as permission-origin"`.
- The first permission update for an existing tracker refreshes rendered diffs
  from the effective latest state so added or changed files appear in chat even
  when the permission request omits diffs. Regressions:
  `lua/agentic/session_manager.test.lua::"marks first permission updates for rendered scope refresh"`,
  and
  `lua/agentic/ui/message_writer.test.lua::"refreshes permission scope from retained latest diffs when update omits them"`.
- An empty replacement on an existing nonempty file stays a deletion preview;
  harmless empty diff entries are no-ops.
- Missing tracker requests route through first render.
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

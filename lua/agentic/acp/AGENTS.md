# Provider system

Use one generic `ACPClient` for every provider; keep no per-provider adapter
files. See ADR 0005. Put provider quirks in protected `ACPClient` methods.

Add a provider as an `acp_providers` entry in
`lua/agentic/config_default.lua`. Runtime flow, lifecycle, and framing: skill
`agentic-acp-protocol-flow`.

## Protocol contracts

- Pass `ConfigOption.id` as `configId` in
  `set_config_option({ sessionId = ..., configId = ..., value = ... }, callback)`,
  never the category string (`"mode"`, `"model"`). `id` and `category` are
  different fields.
- Double-nest the `session/request_permission` response per the ACP spec:
  `{ outcome = { outcome = "selected", optionId = ... } }`.
- Keep sessions with the provider only; list them via `session/list`. Do not add
  a local disk cache fallback.
- Read `replace_all` (snake_case) only in the raw-input diff fallback. No known
  provider sends `replaceAll`.

## Always answer permission requests

`ACPClient:_handle_notification` handles two inbound JSON-RPC shapes with
opposite obligations:

- A **notification** (`session/update`) has no `id`. Nothing waits on it; drop
  it when the subscriber is gone.
- A **request** (`session/request_permission`) has an `id`. The provider blocks
  until that `id` is answered, and the subprocess is shared across every session
  (ADR 0004). One unanswered request hangs the agent for all sessions. Every
  exit path must send one `__send_result`.

`ACPClient:__with_subscriber(session_id, callback, on_missing)` fires
`on_missing` on both misses: no subscriber when the message arrives, and the
subscriber dropped while the `vim.schedule` body is queued. Re-resolve the
subscriber inside the schedule; `cancel_session` can nil it mid-flight.

Only `__handle_request_permission` passes `on_missing` and answers
`{ outcome = "cancelled" }`. Notification call sites pass nothing and return
silently.

### Answer once when dispatch throws

Wrap the permission dispatch body in a `pcall` that logs with `Logger.notify`
and answers `{ outcome = "cancelled" }` on failure.

- The top-level type guard validates only the top level. Subscriber callbacks
  and nested tool-call content can still throw inside the `vim.schedule` body.
  Do not harden `__build_tool_call_message` instead; one boundary guard covers
  all throws.
- Call `Logger.notify` even when `answer` is already a no-op. A silent cancel
  hides UI defects behind a missing prompt.
- Keep `answer` idempotent. A subscriber can call `callback` then throw; the
  `id` is already answered, and a second `__send_result` on one `id` violates
  the protocol. Never overwrite a real `selected` outcome.

### Keep permission state per id

`PermissionManager` keys `pending` by `tool_call_id` and supports out-of-order
`resolve`; the ACP layer must match that.

Keep `answered` and `answer` as locals of each `__handle_request_permission`
invocation, closing over that invocation's `message_id`. Never hoist either onto
`self` or a module-level table: a shared `answered` drops a second answer, and a
shared `message_id` pairs one request's `optionId` with another's `id`.

Each outstanding request owns its failures. A throw in one dispatch cancels only
that `id`; a subscriber dropped between dispatches cancels only the one still
queued; siblings holding a live `answer` closure resolve normally.

`PermissionManager:clear()` calls every pending callback with `nil`, so all
outstanding `id`s answer cancelled. Each `answer` is a distinct closure, so the
fan-out maps one-to-one onto outstanding requests with no double-send.

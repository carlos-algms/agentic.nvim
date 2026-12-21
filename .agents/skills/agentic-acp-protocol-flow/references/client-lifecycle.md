# ACP Client Lifecycle

`ACPClient.state` follows transport state changes and RPC responses.

```mermaid
stateDiagram-v2
    [*] --> disconnected
    disconnected --> connecting: _connect()
    connecting --> connected: spawn ok, pipes open
    connected --> initializing: send initialize
    initializing --> ready: initialize response (auth, if any, sent in-state)
    disconnected --> connecting: reconnect when enabled

    state "any state" as any
    any --> disconnected: process exit
    any --> error: transport error
```

Connect path and reconnect have no test; add one before changing either.

## Invariants

- Run `_drain_pending_callbacks` on every transition to `disconnected` or
  `error`.
- Reject every pending RPC callback with `TRANSPORT_ERROR`. Without draining,
  callers such as `send_prompt`, `create_session`, and `load_session` hang
  forever when the provider dies.
- Flush `when_ready` callbacks registered before ready at the transition.
- Run `when_ready` callbacks registered after ready through `vim.schedule`.

## Sync vs async dispatch

`ACPClient:_handle_message` runs in the libuv stdout callback (fast event
context).

- RPC response callbacks from `_send_request` fire synchronously in fast context.
- Cross session-update notifications through `vim.schedule` inside `ACPClient`,
  so subscribers run on the main loop.
- Wrap buffer writes, most `vim.api.*` calls, and `Logger.notify` from RPC
  callbacks in `vim.schedule`.
- Do not schedule the RPC branch globally. Scheduling defers `initialize` state
  changes and lets same-read notifications observe inconsistent state.
- Do not run notification subscribers synchronously. UI writes crash in fast
  context.

## Reconnect

- `ACPProviderConfig.reconnect` defaults to `false`.
- When enabled, process exit defers two seconds and respawns up to
  `max_reconnect_attempts` times, default 3.
- Reject pending callbacks on each disconnect/error so reconnect does not strand
  callers.

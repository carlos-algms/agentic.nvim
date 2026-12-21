# ACP Transport Framing and Process Lifecycle

## Stdio framing

Provider stdout is newline-delimited JSON-RPC, but reads arrive in arbitrary
chunks.

```text
chunk 1:  ...{"jsonrpc":"2.0","i
chunk 2:  d":1,...}\n{"jsonrpc":"2.0","method
```

Buffer the unterminated tail in the stdout reader in `ACPTransport` (search
`chunks`).

- Keep the unterminated tail across reads.
- A read can dispatch zero or more complete messages.
- Skip empty or whitespace-only lines.
- Call `Logger.notify` on JSON decode failures and continue.
- Decode through `ACPTransport.decode_line`, which passes
  `{ luanil = { object = true, array = true } }`. JSON `null` becomes Lua `nil`,
  not `vim.NIL`.

Keep the partial tail: large payloads exceed a single pipe read; dropping the
tail turns multi-chunk messages into JSON parse errors and message loss.

Decode with `luanil`: `vim.NIL` is truthy userdata. A consumer that
truthiness-guards a decoded field (`if x then ipairs(x)` or `x.field`) crashes
when the provider sends explicit `null`. Removing the opt re-crashes tool-call
content/locations, plan entries, availableCommands, configOptions, and modes.

## Subprocess lifecycle

- Spawn ACP children with `uv.spawn({ detached = true })`.
- On POSIX, `transport:stop` signals the process group with `uv.kill(-pid, 15)`
  and then `uv.kill(-pid, 9)`.
- On Windows, use `process:kill`; libuv maps detached to `DETACHED_PROCESS` and
  process groups behave differently.
- Group kill reaps wrappers that do not forward signals. Descendants can outlive
  a hard `kill -9` of nvim.

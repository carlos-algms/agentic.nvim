# Assert, spy, and stub helpers

Read the helper source before use: `tests/helpers/assert.lua` and
`tests/helpers/spy.lua`. The source is the API reference. Do not use luassert or
Busted APIs from memory.

## Spy and stub traps

- `called_with()` uses `vim.deep_equal`, so it cannot match function arguments;
  inspect `calls[n]` manually
- Calls record `{ arg1, arg2, ..., n = arg_count }`; method calls with `:`
  include `self` first
- On stubs, `returns()` and `invokes()` share one slot; the last call wins
- `reset()` clears calls and `call_count`, not behavior

Always revert stubs and spies in `after_each`. See `references/normal-tests.md`.

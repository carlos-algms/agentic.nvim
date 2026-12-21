# Assert, spy, and stub helpers

Read the helper source before use: `tests/helpers/assert.lua` and
`tests/helpers/spy.lua`. The source is the API reference. Do not use luassert or
Busted APIs from memory.

Always revert stubs and spies in `after_each`. See `references/normal-tests.md`.

---
name: agentic-lua-class
description: >
  Enforced Lua style: class pattern, visibility prefixes (_private,
  __protected), optional-type syntax, LuaCATS annotations. Use before editing
  any .lua file; skipping it causes luals and selene failures.
---

# Lua in agentic.nvim

Load references only when needed:

- `references/inheritance.md`: extending a class or adding inheritance
- `references/luacats.md`: return format, optional types, typed variables, typed-array appends
- `references/runtime-bans.md`: reason and regression test for each banned call

## Class shape

```lua
--- @class agentic.ui.Counter
--- @field label string
--- @field _count integer
local Counter = {}
Counter.__index = Counter

--- @param label string
--- @return agentic.ui.Counter
function Counter:new(label)
    return setmetatable({ label = label, _count = 0 }, self)
end
```

Extending a class or adding inheritance: read `references/inheritance.md` first.

## Lua 5.1, not 5.4

Neovim runs LuaJIT 2.1, which follows Lua 5.1.

- `table.pack` and `table.unpack` are `nil` at runtime. Use `unpack` and
  `{ ... }` with `select("#", ...)`
- `goto` / `::label::` and the `\z` string escape run in LuaJIT, but Selene
  (`std = "vim"`, Lua 5.1 parser) rejects them: parse errors for `goto`,
  `bad_string_escape` for `\z`. `make validate` fails

## `a and b or c` is not a valid ternary

It returns `c` whenever `b` is `false` or `nil`, even when `a` is true. Use it
only when `b` can never be `false` or `nil`; otherwise write an `if`:

```lua
-- Bad: returns "default" when opts.wrap is false
local wrap = opts.wrap ~= nil and opts.wrap or "default"

-- Good
local wrap = opts.wrap
if wrap == nil then
    wrap = "default"
end
```

## Named locals over inlined calls

Keep an intermediate result in a named local instead of inlining the call,
especially in a `for` header:

```lua
-- Bad: StyLua wraps the header, and LuaLS infers less
for _, winid in ipairs(vim.api.nvim_tabpage_list_wins(self:get_visible_tab_id())) do

-- Good
local all_windows = vim.api.nvim_tabpage_list_wins(tab_id)
for _, winid in ipairs(all_windows) do
```

**Never** inline an existing named local during a change.

## Private methods over module-level locals

Prefer a private method (`function Name:_helper()`) over a module-level
`local function`, even when the method does not use `self`:

- Methods can sit anywhere in the file; module-level locals must be defined
  before their first use
- Tests can mock methods but not local functions
- Do not convert a method to a local only because `self` is unused

## LuaLS does not narrow on reassignment

Reassigning a variable does not narrow its type. After
`local lines, err = fn(); lines = lines or {}`, LuaLS still types `lines` as
`string[]|nil`. Introduce a new local instead:

```lua
-- Bad: `lines` stays `string[]|nil`
local lines, err = read_lines(path)
lines = lines or {}

-- Good: `lines` is `string[]`
local result, err = read_lines(path)
local lines = result or {}
```

LuaLS resolves types across files. A type annotation can move to another file
during a refactor (for example payload types into `acp_payloads.lua`) as long as
its name stays the same.

## Visibility

Expose a field only when other modules read it. Everything else is private.

Visibility prefixes are configured in `.luarc.json`:

- `_name`: private. Class methods and fields only
- `__name`: protected, visible to subclasses. Add `--- @protected` (a LuaLS
  limitation); private members need no `@private`
- no prefix: public

Module-level locals never take `_`: `local function helper()` and
`local config = {}` are already private by scope. `local function _helper()`
is wrong.

```lua
--- @class agentic.ui.Counter
--- @field label string read by other modules
--- @field _count integer internal state
local Counter = {}
Counter.__index = Counter
```

## LuaCATS annotation syntax

Space after `---` for descriptions and annotations. Do NOT write param/return
descriptions unless requested. Group related annotations together. Return
format, optional-type rules, typed variables, and typed-array appends: read
`references/luacats.md`.

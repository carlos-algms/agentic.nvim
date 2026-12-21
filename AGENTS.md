# Agents Guide

**agentic.nvim** is a Neovim plugin that emulates Cursor AI IDE behavior,
providing AI-driven code assistance through a chat interface. Neovim 0.11+,
LuaJIT 2.1 (Lua 5.1 semantics).

Reach every other instruction file through the loading table below. Skip any
file already in your context.

## Loading table

Before you act, read every row whose trigger matches. Read it before the first
action.

| You are changing or doing                                                                                      | Read first                                                     |
| -------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------- |
| any `.lua` file                                                                                                | skill `agentic-lua-class`                                      |
| any test: `*.test.lua`, `tests/**`                                                                             | `tests/AGENTS.md`, skill `agentic-testing`                     |
| any file under `lua/agentic/`                                                                                  | `lua/agentic/AGENTS.md`                                        |
| `lua/agentic/ui/**`                                                                                            | `lua/agentic/ui/AGENTS.md`                                     |
| `lua/agentic/ui/{chat_widget,widget_*,window_decoration,buffer_guard}.lua`, `lua/agentic/session_registry.lua` | skill `agentic-ui-widget-lifecycle`                            |
| `lua/agentic/ui/{message_writer,permission_manager,tool_call_*,tool_block_border,todo_list}.lua`               | skill `agentic-ui-message-writer`                              |
| `lua/agentic/acp/**`                                                                                           | `lua/agentic/acp/AGENTS.md`, skill `agentic-acp-protocol-flow` |
| `lua/agentic/utils/**`                                                                                         | `lua/agentic/utils/AGENTS.md`                                  |
| `lua/agentic/session_{manager,navigation,registry,restore,starter}.lua`                                        | skill `agentic-session-lifecycle`                              |
| `lua/agentic/{init,config_default,theme}.lua`, `README.md`, `doc/agentic.txt`                                  | skill `agentic-vimdoc`                                         |
| any `AGENTS.md`, `GLOSSARY.md`, `docs/adr/**`, `.agents/skills/**`, `.coderabbit.yaml`                         | skill `agentic-docs-authoring`                                 |
| opening a PR, branching, committing, staging, or handling a review round                                       | skill `agentic-pr-workflow`                                    |
| reviewing a diff (yours, a subagent's, or a plan review loop)                                                  | skill `agentic-self-review`                                    |
| `rules-report.md` has entries, or you met a rule gap                                                           | skill `agentic-learn`                                          |
| running tests, checks, validation, or CI commands                                                              | skill `agentic-commands`                                       |
| changed any file and are about to end your turn                                                                | skill `agentic-turn-completion`                                |
| ambiguous domain term (Session, Agent, Provider, Tool Call, Diff, Close)                                       | grep `GLOSSARY.md`; read only on a match                       |
| "Why is it done this way?" or "why not X?"                                                                     | grep `docs/adr/`; read only on a match                         |
| ACP schema facts                                                                                               | skill `agentic-acp-docs-and-schema`                            |
| Neovim help, API, or documentation question                                                                    | skill `agentic-neovim-documentation`                           |
| GitHub discussion request                                                                                      | skill `agentic-github-discussion`                              |

The file-scoped rows are mirrored in `.coderabbit.yaml`
(`knowledge_base.code_guidelines.filePatterns`), plus `agentic-self-review` on
every `.lua` file as CodeRabbit's review checklist. Edit both together.

## No assumptions

Read the code before you decide or suggest. Search for existing patterns and
verify types. Forbidden phrases: "this probably...", "I assume...", "it
should...". Never suggest a partial implementation that the user must finish.

## Banned everywhere

Each ban has its reason and regression test in skill `agentic-lua-class`,
reference `references/runtime-bans.md`.

- `vim.notify` -> `Logger.notify`
- any `nvim_*` call from a libuv callback -> `vim.schedule`, then resolve live
  values inside it
- `goto` / `::label::` -> inverted conditions
- module-level mutable state for per-session data -> the owning instance
- global keymaps, or `vim.keymap.set`/`del` with `{ buffer = ... }` ->
  `BufHelpers.keymap_set` / `BufHelpers.keymap_del`
- `vim.api.nvim_list_wins()` for a widget's windows ->
  `nvim_tabpage_list_wins(widget:get_visible_tab_id())`
- `vim.fn.bufwinid` -> `BufHelpers.find_visible_win`
- `nvim_win_set_width` / `nvim_win_set_height` -> `BufHelpers.win_set_width` /
  `BufHelpers.win_set_height`
- bare `nvim_win_is_valid` on a handle held across an event boundary ->
  `BufHelpers.is_win_usable`
- `vim.wo[winid].opt = val` or `nvim_set_option_value(..., { win = ... })` ->
  `vim.wo[winid][0].opt = val`
- `nvim_set_option_value` / `nvim_get_option_value` when `vim.bo` / `vim.wo`
  works
- an unbounded `nvim --headless` -> a `timeout` prefix in the shell, or the
  `timeout` option of `vim.system`. A failing `-c` command never reaches
  `qa!`, and the process hangs

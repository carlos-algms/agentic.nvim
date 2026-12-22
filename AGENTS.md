# Agents Guide

**agentic.nvim** is a Neovim plugin that emulates Cursor AI IDE behavior,
providing AI-driven code assistance through a chat interface. Neovim 0.11+,
LuaJIT 2.1 (Lua 5.1 semantics).

This is a public repository with external contributors using different agents
and editors. Rules must stand alone in `AGENTS.md` and `.agents/skills/`; never
depend on global instructions, personal skills, or machine-local setup.

Access every other instruction file through the loading table. Skip files
already in context.

## Loading table

Reading and exploring code needs nothing below. Before editing, creating,
deleting, or debugging a matching file, or before a listed action, read every
matching row; load it before the first edit.

| You are changing, debugging, or doing                                                                                                                                                            | Read first                                                     |
| ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ | -------------------------------------------------------------- |
| any `.lua` file                                                                                                                                                                                  | skill `agentic-lua-class`                                      |
| writing new Lua code, or editing LuaCATS annotations, types, or interfaces                                                                                                                       | skill `agentic-luacats-types-and-interfaces`                   |
| any test: `*.test.lua`, `tests/**`                                                                                                                                                               | `tests/AGENTS.md`, skill `agentic-testing`                     |
| any file under `lua/agentic/`                                                                                                                                                                    | `lua/agentic/AGENTS.md`                                        |
| `lua/agentic/ui/**`                                                                                                                                                                              | `lua/agentic/ui/AGENTS.md`                                     |
| `lua/agentic/ui/{chat_widget,widget_*,window_decoration,buffer_guard,config_options_modal,diff_coordinator,diff_split_view,diff_preview,tool_call_fold}.lua`, `lua/agentic/session_registry.lua` | skill `agentic-ui-widget-lifecycle`                            |
| `lua/agentic/ui/{message_writer,permission_manager,tool_call_*,tool_block_border,todo_list,status_animation}.lua`                                                                                | skill `agentic-ui-message-writer`                              |
| `lua/agentic/acp/**`                                                                                                                                                                             | `lua/agentic/acp/AGENTS.md`, skill `agentic-acp-protocol-flow` |
| `lua/agentic/provider_switcher.lua`                                                                                                                                                              | skill `agentic-acp-protocol-flow`                              |
| `lua/agentic/utils/**`                                                                                                                                                                           | `lua/agentic/utils/AGENTS.md`                                  |
| `lua/agentic/session_{manager,navigation,registry,restore,starter}.lua`                                                                                                                          | skill `agentic-session-lifecycle`                              |
| `lua/agentic/{init,config_default,theme}.lua`, `README.md`, `doc/agentic.txt`                                                                                                                    | skill `agentic-vimdoc`                                         |
| any `AGENTS.md`, `GLOSSARY.md`, `docs/adr/**`, `docs/reference/**`, `.agents/skills/**`, `.coderabbit.yaml`                                                                                      | skill `agentic-docs-authoring`                                 |
| opening a PR, branching, committing, staging, or handling a review round                                                                                                                         | skill `agentic-pr-workflow`                                    |
| reviewing a diff (yours, a subagent's, or a plan review loop)                                                                                                                                    | skill `agentic-self-review`                                    |
| `rules-report.md` has entries, or you met a rule gap                                                                                                                                             | skill `agentic-learn`                                          |
| changed any file and are about to end your turn                                                                                                                                                  | skill `agentic-turn-completion`                                |
| ambiguous domain term (Session, Agent, Provider, Tool Call, Diff, Close)                                                                                                                         | grep `GLOSSARY.md`; read only on a match                       |
| "Why is it done this way?" or "why not X?"                                                                                                                                                       | grep `docs/adr/`; read only on a match                         |
| ACP schema facts                                                                                                                                                                                 | skill `agentic-acp-docs-and-schema`                            |
| Changing buffer drawing (`virt_lines`, `virt_text`, extmarks, folds, statuscolumn) or any Neovim API/doc question                                                                                | skill `agentic-neovim-documentation`                           |
| GitHub discussion request                                                                                                                                                                        | skill `agentic-github-discussion`                              |

The file-scoped rows are mirrored in `.coderabbit.yaml`
(`knowledge_base.code_guidelines.filePatterns`), plus `agentic-self-review` on
every `.lua` file as CodeRabbit's review checklist. Edit both together.

Skill `<name>` is the file `.agents/skills/<name>/SKILL.md`. Open it directly
ONLY if your tool has no skill loader, or the skill is not in your list.

## No assumptions

Read the code before you decide or suggest. Search for existing patterns and
verify types. Never use "this probably...", "I assume...", "it should...". Do not
suggest a partial implementation that the user must finish.

## Banned everywhere

Reasons are in `docs/reference/runtime-bans.md`.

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

## Commands

- `make test-file FILE=<path>`: one test file, for the red/green loop
- `make test`: the full suite
- `make rules`: `scripts/check-rules.sh`. Banned calls in production code,
  assertions inside deferred callbacks in tests, a committed `rules-report.md`
- `make validate`: `format`, `luals`, `selene`, `test`, `rules`. Each prints
  `{task}: {exit_code}`. Never redirect its output; it writes its own logs to
  `.local/agentic_{format,luals,selene,test,rules}_output.log`. On failure, read
  a log with `tail -n 10` or `rg "error|warning|fail"`, never in full
- CI (`.github/workflows/pr-check.yml`) runs the same checks only when a PR
  touches `lua/`, `tests/`, `scripts/check-rules.sh`, tool configs, or
  `rules-report.md`; docs-only PRs skip CI
- More targets: `Makefile`

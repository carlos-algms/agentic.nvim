---
name: agentic-neovim-documentation
description: >
  Reads Neovim help and API docs from local files, falling back to online. Use
  for Neovim docs, features, or Lua API questions, or before changing buffer
  drawing (`virt_lines`, `virt_text`, extmarks, folds, statuscolumn); guessing an
  API breaks rendering and headless Neovim can hang.
---

# Neovim documentation

Read the doc of every Neovim option you pass before using it.

Do not run `nvim --headless` or any `nvim` command to read help docs. Running
`nvim` can hang, race with the development environment, or interfere with it.
Read the files directly.

Exception: regenerate helptags after a vimdoc edit per skill `agentic-vimdoc`.
That writes tags; it does not read docs.

## Repo-specific API facts

- `nvim_win_text_height(winid, opts)` returns a table (`all`, `fill`, `end_row`,
  `end_vcol`), not an integer. Read the line count from `result.all` and guard
  with `type(result) ~= "table"`. Used in `WidgetLayout` and
  `tool_call_fold.lua`.
- `virt_lines` chunks never wrap. Neovim truncates a virtual line wider than the
  window (`virt_lines_overflow` defaults to `"trunc"`), while a real buffer line
  wraps with `'wrap'`. Pre-wrap the text with `strdisplaywidth`, split words
  wider than a whole row, and count the resulting rows in the window height.
- Assigning a table to `vim.b[...]`, `vim.w[...]`, or `vim.t[...]` stores a copy,
  not a reference. Do not call `vim.deepcopy()` when seeding from a module
  constant; mutating the original later does not change the stored value.
- `vim.fn.bufadd` / `vim.fn.bufnr` do not read the file from disk until the
  buffer is loaded. Buffer-modifying API calls such as `nvim_buf_set_lines`
  load it, which reads the file in that same tick, even when no window shows
  it.

## Lookup

Read local runtime docs first; they match the installed Neovim version.

- macOS Homebrew: `/opt/homebrew/Cellar/neovim/*/share/nvim/runtime/doc/`
- Linux Snap: `/snap/nvim/current/usr/share/nvim/runtime/doc/`
- Linux Brew: `/home/linuxbrew/.linuxbrew/Cellar/neovim/*/share/nvim/runtime/doc/`

Last resort if none exist: locate the Neovim installation (for example
`command -v nvim` or the package manager) and infer the runtime `doc/` folder
from its install prefix.

Use `rg` or `grep` in the runtime docs folder to find the file that contains the
topic; do not assume a file contains it based on the filename.

If local lookup fails, fetch the raw file for the installed tag:
`https://raw.githubusercontent.com/neovim/neovim/refs/tags/v<version>/runtime/doc/<doc-name>.txt`.

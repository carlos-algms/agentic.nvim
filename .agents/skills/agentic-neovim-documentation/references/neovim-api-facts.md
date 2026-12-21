# Neovim API facts

Neovim behaviors this repo relies on.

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
  buffer is shown in a window. Creating and changing a buffer in the same tick
  costs no I/O and shows nothing.

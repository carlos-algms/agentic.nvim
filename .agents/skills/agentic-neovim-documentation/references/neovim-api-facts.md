# Neovim API facts

Neovim behaviors used in this repo. They are facts about Neovim, not repo
choices, and answer questions reviewers ask often.

- `nvim_win_text_height(winid, opts)` returns a table, not an integer
  (`all`, `fill`, `end_row`, `end_vcol`). Read the line count from
  `result.all`, and guard with `type(result) ~= "table"`. Examples:
  `WidgetLayout`, `tool_call_fold.lua`.
- `virt_lines` chunks never wrap. Neovim truncates a virtual line wider than the
  window (`virt_lines_overflow` defaults to `"trunc"`), while a real buffer line
  wraps with `'wrap'`. Pre-wrap the text with `strdisplaywidth`, split a word
  wider than a whole row, and count the resulting rows in the window height.
  Regression:
  `lua/agentic/ui/config_options_modal.test.lua::"splits a single word wider than the modal"`.
- Assigning a table to `vim.b[...]`, `vim.w[...]`, or `vim.t[...]` stores a
  copy, not a reference. `vim.deepcopy()` is not needed when seeding them from a
  module constant, and mutating the original later does not change the stored
  value.
- `vim.fn.bufadd` / `vim.fn.bufnr` do not read the file from disk until the
  buffer is shown in a window. Creating a buffer and changing it in the same
  tick costs no I/O and shows nothing.

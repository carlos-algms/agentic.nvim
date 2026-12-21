---
name: agentic-neovim-documentation
description: >
  Reads Neovim help and API docs from local files, falling back to online. Use
  for Neovim docs, features, or Lua API questions.
---

# Neovim documentation

Repo-specific Neovim API facts: read `references/neovim-api-facts.md`.

Read the doc of every Neovim option you pass before using it.

Do not run `nvim --headless` or any `nvim` command to read help docs. Running
`nvim` can hang, race with the development environment, or interfere with it.
Read the files directly.

Exception: regenerate helptags after a vimdoc edit per skill `agentic-vimdoc`.
That writes tags; it does not read docs.

## Lookup

Read local runtime docs first; they match the installed Neovim version.

- macOS Homebrew: `/opt/homebrew/Cellar/neovim/*/share/nvim/runtime/doc/`
- Linux Snap: `/snap/nvim/current/usr/share/nvim/runtime/doc/`

Use `rg` or `grep` in the runtime docs folder to find the file that contains the
topic; do not assume a file contains it.

If local lookup fails, fetch the raw file for the installed tag:
`https://raw.githubusercontent.com/neovim/neovim/refs/tags/v<version>/runtime/doc/<doc-name>.txt`.

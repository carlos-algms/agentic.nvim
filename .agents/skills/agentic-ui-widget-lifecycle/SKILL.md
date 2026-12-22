---
name: agentic-ui-widget-lifecycle
description: >
  Rules for ChatWidget window lifecycle. Use before editing or debugging
  ChatWidget show/hide/destroy, WidgetLayout, WidgetRegistry, WindowDecoration,
  BufferGuard, SessionRegistry.show_session, the hidden chat float, fallback
  windows, Fold.setup_window, ConfigOptionsModal, DiffCoordinator, DiffSplitView,
  DiffPreview, or any programmatic window close; wrong closes lose tabpages or
  folds.
---

# ChatWidget lifecycle

Widget windows are disposable; buffers persist.

## Diff preview

Load `references/diff-preview.md` before changing diff preview selection,
ownership, or composition. Preview only the first path group in both layouts;
render every diff in the chat Tool Call Block. Keep ownership per session and
displayed path.

## State machine

```mermaid
stateDiagram-v2
    [*] --> hidden
    hidden --> visible: show()<br/>create fresh windows<br/>reapply window-local opts
    visible --> hidden: hide()<br/>close + destroy widget windows<br/>buffers persist

    state "destroy()" as destroy
    visible --> destroy
    hidden --> destroy

    destroy --> [*]: WidgetLayout.close(win_nrs)<br/>then buffers deleted<br/>(close skips handles whose tabpage is gone)
```

Each state transition needs a test; a transition without one is a gap: add the
test or delete the transition.

## Rules

- `show` after `hide` creates fresh windows and applies every window-local
  option. `show` on a visible widget reuses its live windows; it reopens nothing.
- Before closing widget windows, `hide` ensures a non-widget fallback window
  exists in the same tabpage. If `has_non_agentic_window` returns false, call
  `open_editor_window`. Skipping this closes the user's tabpage: closing the last
  window of a non-current tabpage closes that tabpage silently, and E444 only
  fires when it is also the last tabpage. See `ChatWidget:hide`.
- A caller that reaches `hide` across an async boundary MUST pass the tabpage it
  captured before the defer, as `hide(keep_insert, tabpage)`. `WinClosed` fires
  on `win_nrs.chat` and invalidates it before the scheduled `hide` runs; without
  the captured tabpage `get_visible_tab_id()` returns nil, `_ensure_fallback_window`
  returns early, and closing the last window takes down a widget-only tabpage.
  Only the tabpage identity crosses the boundary; `_ensure_fallback_window` and
  `has_non_agentic_window` still re-check `nvim_tabpage_is_valid`.
- `ChatWidget:open_editor_window` anchors on the first usable window in
  `win_nrs`, preferring chat. Do not return nil when `win_nrs.chat` is dead; that
  path loses the tabpage.
- Programmatic window closes (`hide`, layout rotation) MUST wrap the close call
  in `ChatWidget:_avoid_auto_close_cmd`. The wrapper sets `self._closing = true`
  so the `WinClosed` autocmd skips its auto-close-on-user-close branch. Without
  the wrapper the autocmd triggers a recursive close.
- `destroy` never routes through `hide`, but both share
  `ChatWidget:_ensure_fallback_window`. It calls that, then `WidgetLayout.close`
  on `win_nrs`, then deletes buffers. It skips hidden-float recreation, size
  capture, and `stopinsert` suppression because a destroyed widget is never
  shown again. `WidgetLayout.close` skips every handle whose tabpage is gone,
  keeping tabclose teardown safe on 0.11.x.
  - The fallback is mandatory: `SessionRegistry.show_session` hides non-target
    widgets in the current tabpage and hides the target at its previous
    placement. Destroying a widget in another tabpage reaches `WidgetLayout.close`
    there; without the fallback the tabpage disappears under the user. Reachable
    from `Agentic.destroy_session` and restore's explicit
    `Destroy current session` choice.
  - **Run the fallback before `WidgetRegistry.unregister`.** `has_non_agentic_window`
    excludes windows showing a registered widget buffer; after unregistering,
    the widget's own chat window looks like a valid fallback and gets handed
    back.
- `destroy` closes `win_nrs` without `_avoid_auto_close_cmd`: it deletes the
  `AgenticWinClosed_<chat bufnr>` augroup before closing, so no listener reads
  `self._closing`. `_close_hidden_chat_window` is also exempt because its handle
  is not tracked by the WinClosed watcher. Any other close path that runs while
  the augroup exists MUST wrap.

## Widget buffers and windows

- Widget buffers are `buflisted = false` and `buftype = nofile`. Each widget
  window records its buffer in `vim.w[winid].agentic_bufnr`, 1:1. `BufferGuard`
  restores buffers if the user swaps one; users cannot swap widget buffers.
- The `WinClosed` autocmd hides the whole widget when the user closes any one
  widget window. The widget is one unit.

## Background sessions

- Never surface a background session from a content callback. `FileList`,
  `CodeSelection`, `DiagnosticsList`, and `TodoList` `on_change` handlers call
  `ChatWidget:rerender`, which no-ops when `get_visible_tab_id()` is nil. Calling
  `show` there opens a second widget in the current tabpage. The update survives:
  panel buffers are written before `on_change` fires, and `show_layout` decides
  each panel window from buffer emptiness at show time.
- An empty panel follows the same rules. `open_or_resize_dynamic_window` closes
  the panel window instead of opening one. That close runs asynchronously, so
  the cached handle can belong to a tabpage the user has closed: stale-valid on
  0.11.x. Check `BufHelpers.is_win_usable`, not bare validity, and do not move
  the cursor out of the user's tab.
- Do not reuse a cached panel handle from another tabpage. Close it when the
  panel is reopened. Reusing it splits one widget's topology across two tabs and
  leaves an untracked window after `win_nrs` is repointed.

## Layout, fold, and decoration traps

- `style = "minimal"` on panel windows stores an empty fold map in the buffer's
  last-window memory and wipes manual folds across reopens.
- Only `Fold.setup_window` (`lua/agentic/ui/tool_call_fold.lua`) may write
  `foldmethod` / `foldlevel`. The set-handler triggers even on no-op assigns and
  closes the user's `zo`-opened folds. See ADR 0001.
- Do not call `nvim_win_close` or `nvim_win_call` after tabclose. The handle
  returns valid from `nvim_win_is_valid` but segfaults on 0.11.5. Use
  `BufHelpers.is_win_usable(winid)` per window, not once per loop. It backs
  `WidgetLayout.close`, `WidgetLayout.close_optional_window`, the empty-panel
  close in `open_or_resize_dynamic_window`, and both handles in
  `DiffSplitView.clear_split_diff`. Bare `nvim_win_is_valid` is fine for reading
  geometry and deciding whether to open a window.
- Two windows holding the chat buffer concurrently break fold-state preservation.
  See ADR 0001.
- Normal `:edit` on a widget buffer allocates a separate foreign buffer; the
  widget buffer keeps its identity and `nofile` type. `BufferGuard.on_buf_enter`
  restores the widget buffer when `cur_buf ~= expected`, and `redirect_foreign`
  moves the foreign buffer to a non-widget window in the same tabpage and focuses
  it. Normal widget operations do not reach the named non-`nofile` in-place
  replacement branch in `BufferGuard.on_buf_enter`.
- Recompute a content-sized float height in the function that rewrites the
  content. `ConfigOptionsModal._render` rewrites buffer rows and virtual lines,
  and `AgentConfigOptions.set_options` replaces the option array after config
  changes; an open-time height clips new rows.
- `WindowDecoration`'s header-state getter returns the owning widget's
  `ChatWidget.headers` table; mutate it in place. There is no setter; a copying
  setter would drop concurrent edits. With no owning widget the getter
  deep-copies module defaults, so mutations on that path are discarded. Do not
  treat the fallback as shared state.
- Do not call `nvim_buf_set_name` directly on widget buffers. Session restore
  (`mksession` with `blank`) persists agentic buffer names, and direct calls
  raise E95 on reopen. Use `WindowDecoration._set_buffer_name`, which renames
  any existing holder to `<name>-old-N`.

## Hidden chat float

A hidden chat floating window keeps the chat buffer attached while the widget is
hidden so manual folds can be applied while closed. See ADR 0001.

- Open it with `hide = true`, `focusable = false`, and `noautocmd = true`. The
  user cannot reach it: `<C-w>w`/`<C-w>p`, `:wincmd`, and `:buffer` skip it.
  `nvim_list_wins()` returns it, but interactive navigation does not visit it.
  Only code holding `widget._hidden_chat_winid` can target it. Treat it as an
  internal handle, not a window the user can focus. Do not add keymaps,
  buffer-local autocmds expecting user focus, or UX that assumes user action
  inside it.
- Close the previous hidden float before opening a new one. Overwriting the
  stored winid leaks the prior window.

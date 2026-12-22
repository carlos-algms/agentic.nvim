# Diff preview rules

Read before changing `DiffPreview`, `DiffCoordinator`, or `DiffSplitView`
behavior.

## Selection and scope

- Providers can send diffs for several paths in one tool call or permission
  request. Preview only the first path group in both layouts: first file in
  provider diff order, same-file diffs combined. Render every diff in the chat
  Tool Call Block. Extra files would open more split window pairs or overwrite
  the single inline preview buffer.
- A permission update refreshes rendered diffs from the latest provider state,
  including when the update omits diffs. Ordinary updates keep rendered diffs
  frozen. Provider path rules: skill `agentic-acp-protocol-flow`, reference
  `references/tool-calls-permissions.md`.

## Ownership and lifecycle

- Track the path each tool call displayed and clear it even after rendered diffs
  are emptied. Clear and terminal cleanup use only that recorded path, never a
  fallback to the Tool Call Block's provider paths.
- Completion cleans and failure discards only a suggestion whose path that call
  displayed and that still belongs to that tool call.
- Clear checks ownership on the resource being cleared: a matching split clears
  even when another call owns an unrelated inline preview. Clearing skips a
  successor inline preview, split entry, or persisted suggestion buffer.
- Empty-replacement classification uses preview content only from the owning
  tool call; otherwise it checks the original target.
- Preview ownership is per-session state: a second session never overwrites
  another session's inline preview or suggestion buffer.
- A pending duplicate permission request must not show a preview or refresh
  rendered chat diffs. Provider rules: skill `agentic-acp-protocol-flow`,
  reference `references/tool-calls-permissions.md`.

## Composition

- Compose same-file diffs in provider order in both layouts; later diffs may
  depend on earlier inserted text.
- Skip an empty replacement only when the original target and owned preview are
  empty or absent; otherwise render a deletion preview in both layouts.
- Composition back to original content retires the preview without inline
  fallback. Later same-file entries continue composing after an intermediate
  retirement.
- Resolve the preview window before mutating an owned suggestion so a failed
  no-window refresh leaves the previous suggestion intact.
- New-file suggestions compose against their buffer. An empty composed
  suggestion stays read-only. A successor call with an old-text diff does not
  compose against another call's active suggestion.
- Rejection cleanup deletes only suggestion buffers with no disk file, never
  real loaded buffers. A failed inline append warns that the retained preview is
  partial.

## Traps

- `vim.fn.bufnr(path)` matches suggestion buffer names like
  `<smart path> (suggestion <state>)`: a plain lookup for an existing file can
  hit a preview buffer. Exclude `_agentic_suggestion_for` buffers or compare the
  suggestion owner.

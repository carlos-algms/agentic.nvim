---
name: agentic-self-review
description: >
  Reviews a diff before commit: tests can fail, routed rules hold for changed
  files, unchanged siblings still hold. Runs no full gate. Use to review a diff:
  yours, a sub-agent's, or as plan-review loop reviewer.
---

# Self-review

One review per diff. If this diff already passed a review and no file changed
since, do not review it again.

Run read-only commands only, plus `make test-file FILE=<path>` for the revert
check in step 1. This review trusts the gates that already passed: never run
`make validate`, `make test`, lint, or types.

## Checklist

Create a task list with these items. Mark each `completed` only when it is done
for every changed file.

1. **Tests can fail.** For each new or changed assertion, name the value that
   would make it fail. None reachable -> the assertion is decoration. For a
   bug-fix test, undo the fix, run `make test-file FILE=<path>`, confirm red,
   restore the fix
2. **Observable effect.** Does an assertion read a private field that both the
   correct and the broken branch write? Then it cannot fail. Assert the public
   effect instead
3. **Async.** No assertion inside a `vim.schedule`, `vim.defer_fn`, timer, or
   coroutine callback. Store the value, assert in the `it()` body
4. **Cleanup.** Stubs reverted before assertions or in `after_each`; no
   discarded `pcall` result, including teardown cleanup (collect failures,
   finish cleanup and restore config, then assert); teardown compares handle
   sets, not counts
5. **Rule sweep.** For each changed file, open every doc its router row names.
   Check every rule in those docs against the diff, not only the rules you
   remember. Include test mocks: they follow the same rules as production code
6. **New rules.** If the diff adds or edits a rule in any `AGENTS.md` or skill,
   check that rule against every function in the same diff. A new runtime rule
   must cite a test
7. **Siblings.** For each fixed or guarded path, read the unchanged sibling
   paths in the same function and its callers (`rg` the symbol). Does the
   change's premise make any unchanged line wrong? A `pcall` in a callee hides
   a violation: no error, no failing test. Do not treat a caught error as
   handled until you know what it hid, including partial editor state a failed
   call already changed
8. **Transitive context.** For code that runs in a libuv callback, follow every
   call it makes. The fast-event ban applies to the whole call chain
9. **Docs drift.** For each symbol or behavior the diff changes, `rg` it across
   `docs/`, `doc/`, `README.md`, `CONTRIBUTING.md`, every `AGENTS.md`, and
   `.agents/skills/`. Re-read each hit against the code. One contract stated in
   several places drifts in one copy
10. **Rule gaps.** Every gap found goes in the `Rule gaps` list of your final
    report: file, rule, what happened. The agent that receives the report
    appends it to `rules-report.md`. A gap in an area you own is fixed in the
    same change, per skill `agentic-learn`
11. **Representation swap.** Content moving between real lines and
    `virt_lines`/`virt_text`, folds, or statuscolumn: list what the old surface
    gave for free (`'wrap'`, fold level, `'scrolloff'`, conceal, syntax) and
    prove the new one matches. Any loss is a tradeoff: stop and ask the user
    before implementing it
12. **All access paths.** For shared state or a shared buffer with an owner,
    enumerate every path that reads, mutates, or clears it (first diff vs
    append, suggestion vs existing file, split vs inline, clear vs cleanup,
    preview vs hooks). Guard each path; an ownership check on one branch is not
    enough. Compare identity keys only after canonicalizing them with the same
    helper used to store or tear down the state
13. **Latest vs rendered.** Permission previews, hooks, and handoff are side
    effects: check they read latest provider state and complete path
    collections, not the frozen render snapshot. Clean up the instance that
    was actually displayed, not the latest or rendered path. Presence, not
    length, decides collection replacement: a present empty list clears derived
    state; omitted keeps prior. Merge independent sources for union effects
    instead of fallback-only; a pathless surviving diff uses the stored latest
    path only while diffs exist. Raw-input targets are independent provenance,
    not a fallback suppressed by locations or diff presence, but an actual
    canonical diff-path change on a single-file location retarget abandons the
    stale raw target; repeating the same path preserves it, while a replacement
    diff plus locations abandons raw only on an actual target change when raw is
    not among incoming targets. A location-only update, an empty collection, or
    a replayed/copied tool-call ID is a boundary case
14. **Layout and boundary parity.** When both inline and split layouts
    implement a feature, check both. Test empty results, meaningful trailing
    blank lines, one-shot normalization, and duplicate path spellings; they are
    where regressions survive. Derived line arrays must not be normalized again
    and a successful no-change composition retires the preview instead of
    falling back to a failed match, in every layout. A failed owned same-file
    append keeps the preview already shown for that file, never clears it, falls
    back to matching against the original source, or lets a later hunk replace
    earlier annotations. A preview left showing earlier content, in split,
    inline, or new-file suggestion layout, carries an explicit incomplete
    outcome so callers stop applying later hunks instead of treating the
    partial preview as success; a failed or thrown first hunk stops the sequence
    instead of opening a later hunk alone, while a harmless empty hunk is a
    distinct no-op outcome that keeps later hunks running. Classify it only
    after checking any composed preview: an existing nonempty target (disk file
    or loaded buffer) renders an empty replacement as deletion, and owned
    appends clear or replace composed split, inline, and suggestion previews,
    including repeated empty replacements of an already-empty owned split; only
    a genuinely empty target is a no-op. Rejection cleanup deletes only
    suggestion buffers with no disk file, never real loaded buffers with unsaved
    work. Resolve the window before rewriting an owned suggestion refresh so a
    nil window keeps earlier content and marks it incomplete. A retirement is a handled outcome distinct from failure, so no
    fallback renders a false edit. A
    foreign-owned preview is never reported as displayed or allowed to fall
    through to another layout, and refusal warns with owner and requester IDs.
    Retiring a preview clears its displayed record so it is not later stored as
    accepted. Compare composed arrays directly; normalize disk-read lines at their input
    boundary so meaningful trailing blank lines survive; only a zero-line
    composed result becomes `{ "" }` to match an empty buffer
15. **Repeated events.** For live updates that can repeat (completion,
    permission updates), make each side effect idempotent per request and file,
    not just per event. Repeated terminal updates must not enqueue hooks twice;
    a later completion that adds a file must still notify that new file once.
    Reject duplicate permission requests before hooks, preview show, or clear
    callbacks, and restore the full pre-update provider snapshot (rendered and
    latest diffs/file paths, raw target, collections, history record) because
    ACP sends the duplicate's tool-call update first; the pending original keeps
    its displayed path. Retarget and ownership gates read the effective stored
    state, not only the incoming payload. A replayed tracker's historical hook
    metadata must not feed any later live update reusing the same id, and a
    replacement diff plus locations abandons stale raw provenance only on an
    actual target change when raw is not among incoming targets; repeating the
    same target preserves raw. Explicit content diffs take precedence over a
    different rawInput path. Suggestion buffers keep a persistent
    per-tool-call owner check after acceptance clears active preview state, and
    cleanup falls back to the latest provider target before rendered data, and
    every accepted suggestion path is retained as a set until terminal cleanup
    even after later retargets, and failed calls discard every owned suggestion
    instead of promoting it. The persistent suggestion owner gates rejection
    too, and rejection classification reads option kind not option ID. Duplicate
    permission-origin updates are skipped before message rendering, not painted
    then rolled back. The first permission update refreshes rendered chat diffs
    from the effective latest state so files added or changed by an earlier
    update are visible even when the permission request omits diffs; ordinary
    updates keep rendered diffs frozen. Hook payloads resolve editor state in the scheduled
    callback, but entity identity is captured before scheduling: the edit hook
    captures its bound loaded buffer, then the callback revalidates that
    captured handle and its path binding, passing nil when the binding no longer
    holds and never resolving a replacement buffer loaded later at the same
    path. Stable request/session identity is also captured before scheduling.
    Hook dispatch is delivery success; callback retry belongs to the hook

## Output

Report findings as `file:symbol - problem - fix`. Fix them, or hand them back
to the agent that owns the commit. Report "no findings" when there are none.

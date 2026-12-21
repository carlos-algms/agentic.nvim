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
12. **All access paths.** List every read, mutate, and clear path for shared
    state or buffers with an owner (first diff vs append, suggestion vs existing
    file, split vs inline, clear vs cleanup, preview vs hooks). Guard ownership
    on each path. Compare identity only after canonicalizing with the same
    helper used to store or tear down state
13. **Latest vs rendered.** Side effects read latest provider state and
    complete path collections, not frozen renders. Clean up the displayed
    instance, not the latest or rendered path. Presence, not length, replaces
    provider collections. Union independent path sources for effects; retarget
    per-file diffs only on single-file calls; treat `raw_file_path` as
    independent provenance and drop it only on an actual target change when raw
    is not incoming. Keep snapshot rollback for duplicate permission requests
14. **Layout and boundary parity.** When inline and split both implement a
    feature, test both: empty results, meaningful trailing blank lines, path
    aliases, and one-shot normalization. Failure keeps the existing preview and
    reports incomplete so callers stop later hunks; no-op and retirement are
    distinct outcomes classified after composition; no fallback renders a false
    edit; a foreign preview is never reported as displayed. Rejection cleanup
    deletes a suggestion buffer only without a disk file. Resolve the window
    before rewriting an owned suggestion
15. **Repeated events.** Make side effects idempotent per request and file for
    repeated completion and permission updates. Reject duplicate permission
    requests before hooks, preview show, or callback clear; skip their
    permission-origin update before rendering; restore the snapshot captured
    while pending; the pending original keeps its displayed path. A replay's
    hook metadata never feeds a later live update. Capture entity identity and
    bound handles before scheduling; revalidate that handle and path binding in
    the callback and pass nil if it changed. Record hook delivery before
    scheduling; the hook owns retry

## Output

Report findings as `file:symbol - problem - fix`. Fix them, or hand them back
to the agent that owns the commit. Report "no findings" when there are none.

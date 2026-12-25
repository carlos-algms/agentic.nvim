---
name: agentic-learn
description: >
  Turns rule gaps into routed, verified rules and empties rules-report.md. Use
  when a rule was missing, wrong, or broken; a review finding was fixed or
  rejected; a sub-agent report has a "Rule gaps" list; or rules-report.md
  exists.
---

# Learn from rule gaps

Write durable rules next to the code they govern. A rule kept in memory is lost
to the next task. A rule gap is a rule that was missing, wrong, or that you
broke and had to fix. A rule the code contradicts is wrong: fix the rule, do not
follow it.

## Triggers

| What happened                             | Question to ask                                   |
| ----------------------------------------- | ------------------------------------------------- |
| You fixed a valid review finding          | Would a written rule have prevented it?           |
| You rejected a review finding             | Is the rejection a fact about the whole codebase? |
| The user corrected you mid-task           | Would a written rule have prevented it?           |
| A rule did not match the code             | Which one is wrong: the rule or the code?         |
| A sub-agent report has a `Rule gaps` list | Append it to `rules-report.md`, then process it   |
| `rules-report.md` exists                  | Process every entry                               |

Skip one-off suppressions ("ignore this line"); they are not rules.

## `rules-report.md`

Queue of gaps not fixed yet. It lives at the repo root, untracked and NOT
gitignored, so `git status` shows it until empty. Never stage or commit it; CI
fails a PR that contains it.

The agent that owns the commit or area fixes the rule in the same change.
A sub-agent or read-only agent never edits the rule or writes `rules-report.md`;
it ends its final report with a `Rule gaps` list: file, rule, what happened. The
receiving agent appends that list to `rules-report.md` and processes it. One
entry per gap:

```markdown
- 2026-10-04 | lua/agentic/ui/chat_widget.lua | rule: skill agentic-ui-widget-lifecycle |
  gap: wrong | rule says X, code does Y
```

`gap` is one of `missing`, `wrong`, `broken` (the rule exists and was not
followed).

## Processing a gap

1. Verify the gap against the current code. Read the code; do not trust the
   report.
2. `wrong`: fix or delete the rule. Treat the code as truth unless the gap shows
   a bug; then fix the bug with TDD and keep the rule.
3. `missing`: write the rule where the loading table sends that file. For a
   runtime rule, follow skill `agentic-docs-authoring`: add a test under a
   `describe()` block named after the invariant it protects, and do not cite
   the test in docs. For a banned token, follow the `BANNED` list procedure in
   the same skill.
4. `broken`: the rule exists and was not read or followed. Move it closer to the
   code, add it to the loading table, or make it mechanical. Rewording alone
   rarely helps.
5. Remove the entry from `rules-report.md`; delete the file when empty.

Rules go into the same change as the fix that revealed them.

## CodeRabbit learnings export

CodeRabbit keeps its own learnings. To move them into the repo, export
`learnings.csv` from the CodeRabbit dashboard, sort by usage, treat each
prescriptive learning or API fact above about 100 uses as a `missing` gap, and
leave suppressions ("intentional", "do not flag") in CodeRabbit.

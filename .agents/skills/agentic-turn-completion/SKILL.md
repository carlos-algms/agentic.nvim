---
name: agentic-turn-completion
description: >
  End-of-turn checklist after changing any file. Use before ending a turn that
  created, edited, or deleted files in this repo.
---

# Turn completion

Applies when you changed any file. Your turn is not complete until every item
is done.

**Deduplication rule**: if a sub-agent or an earlier step already completed an
item and no file changed after it, do NOT do it again. Do it again only after a
new change.

Create a task list with these items. Mark an item `completed` only when its
check is done:

```markdown
- [ ] Re-read every changed file. Remove comments you added that are obvious
      or that nobody asked for
- [ ] Changed `.lua` files: `make validate` passes. On failure, fix and run it
      again. Run it ONLY when a `.lua` file changed; a change to `.md`, vimdoc,
      skills, or `scripts/` alone never runs it (a changed script runs
      `make rules`)
- [ ] Changed docs: format them (markdown: one `prettier --write` call over all
      changed `.md` files; vimdoc: run the helptags command in skill
      `agentic-vimdoc`)
- [ ] The diff passed one review: the plan review loop, or skill
      `agentic-self-review` for work outside a plan
- [ ] Every rule gap you met is fixed in this change, or listed in the `Rule gaps` list of your final report
```

If an item fails: fix it, then redo that item and every item after it.

You are FORBIDDEN from:

- Ending your turn with an unchecked item
- Claiming "it should work" without running the command
- Skipping an item because the change is small

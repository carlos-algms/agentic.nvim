---
name: agentic-docs-authoring
description: >
  Rules for writing agent docs: anti-staleness, rule tests, loading table and
  .coderabbit.yaml sync, ADR template, glossary. Use before editing AGENTS.md,
  GLOSSARY.md, docs/adr/**, .agents/skills/**, or .coderabbit.yaml.
---

# Writing agent docs

Write for fresh agents with no prior context. State what to do and what breaks
if you do not. Add an example only when the trap is not obvious.

## Style

- Write imperatively: action, then a terse reason why the rule exists.
- Drop storytelling, history, and narration. Keep only what changes behavior.
- Cite module and symbol, never line numbers.
- Do not cite test files, test names, or test cases in docs. Tests state their
  own purpose in `describe()` blocks; the test file is the source of truth.

## Where a rule goes

- Root `AGENTS.md` holds repo identity, the loading table, and rules that apply
  to every edit (`No assumptions`, `Banned everywhere`)
- Route by file or action using the loading table in root `AGENTS.md`
- Put a subsystem rule in that folder's `AGENTS.md` or the skill the loading
  table points to for those files
- Put procedure (steps to follow) in a skill. Put rules (what must or must not
  be true) in `AGENTS.md` or the routed skill
- Put long detail, failure examples, and API facts in a skill's `references/`
  file and link it from the skill. Keep `SKILL.md` to triggers, short rules, and
  links

## Loading table and `.coderabbit.yaml` stay in sync

The file-scoped rows of the loading table in root `AGENTS.md` and
`knowledge_base.code_guidelines.filePatterns` in `.coderabbit.yaml` describe the
same mapping. CodeRabbit applies a nested `AGENTS.md` to its own folder and all
subfolders. It also auto-discovers every `.agents/skills/<name>/SKILL.md` as an
"Agent Skill"; an `applyTo` entry in `.coderabbit.yaml` scopes a skill to the
files it governs. To stop CodeRabbit from using a skill, trash its row on the
Code Guidelines page of the CodeRabbit UI.

When you add, move, or delete a routed doc, change both files in the same
change.

## Anti-staleness

- Do not paste the implementation. Code blocks are for teaching examples (right
  vs. wrong patterns) and signatures.
- If the code answers a question in one read, write a pointer, not a description.
  Docs hold what the code cannot show: traps, bans, invariants, and reasons.
- Do not draw diagrams that copy code structure or call order. Use an ordered
  list of `Module.symbol` pointers. A state machine or contract diagram is
  allowed when it states the behavior and reason; do not cite tests in it.
- Make every "why" name an observable failure (flicker, crash, lost fold). If
  the failure is gone, delete the rule.
- Fix a rule the code contradicts in the same change.

## A runtime rule needs a test

A new "FORBIDDEN" or "MUST" rule about runtime behavior needs a test that fails
without the rule. Group that test under a `describe()` block that states the
invariant and why it exists. Do not cite the test in the rule. Pure-style rules
(formatting, naming, docs) are exempt. A pure fact with no possible test (for
example "this API returns a table") is allowed when written as a fact, not a
rule.

A banned token (a call that must never appear) also goes into the `BANNED` list
in `scripts/check-rules.sh`, with a matching line in its `self_test` fixture and
the expected hit count bumped. `make rules` runs it. Skip this when Selene or
LuaLS already fails `make validate` on the token (`goto`).

When your change adds or edits a rule, check that rule against every function in
the same diff.

## Fences

Fenced code blocks MUST have a language hint. Use `text` for free-form ASCII,
`mermaid` for diagrams, and the real language otherwise (`lua`, `bash`,
`markdown`). CodeRabbit and markdownlint flag bare fences (MD040).

## ADRs

The `grill-with-docs` skill ships a minimal ADR template. Its path and 4-digit
numbering match this repo; its template does NOT. Use `docs/adr/README.md`
verbatim. Keep the `Rejected / superseded alternatives` table and `Changelog`.
Changelog rows contain only the date and change summary.

## GLOSSARY.md

Glossary only, no implementation. Keep only ambiguous and domain-specific terms,
and dedupe overlapping entries. Add overloaded terms as they come up. Not a
spec, scratchpad, or design doc.

## User-facing docs

`doc/agentic.txt`, `README.md`, and help tags are for users. Describe behavior,
configuration, keymaps, and public APIs. Do not add implementation details,
internal module names, or agent workflow rules.

## After editing

Run one `prettier --write` call over all changed `.md` files. `make validate`
is not needed for docs-only changes.

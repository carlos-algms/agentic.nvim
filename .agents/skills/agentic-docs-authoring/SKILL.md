---
name: agentic-docs-authoring
description: >
  Rules for writing self-contained agent docs in a public repo: anti-staleness,
  rule tests, loading table and .coderabbit.yaml sync, ADR template, glossary.
  Use before editing AGENTS.md, GLOSSARY.md, docs/adr/**, docs/reference/**,
  .agents/skills/**, or .coderabbit.yaml.
---

# Writing agent docs

Write for fresh agents with no prior context and contributors who do not share
your global configuration. Every rule must live in this repo's `AGENTS.md`
files or `.agents/skills`; never point to global or personal skills. State what
to do and what breaks if you do not. Add an example only when the trap is not
obvious.

## Style

- Write imperatively: action, then a terse reason why the rule exists.
- Drop storytelling, history, and narration. Keep only what changes behavior.
- Cite module and symbol, never line numbers.
- Do not cite test files, test names, or test cases in docs. `describe()`
  blocks name the invariant they protect; the test file is the source of truth.

## Where a rule goes

- Root `AGENTS.md` holds repo identity, the loading table, repo-wide commands,
  and rules that apply to every edit (`No assumptions`, `Banned everywhere`)
- Route by file or action using the loading table in root `AGENTS.md`
- Put a subsystem rule in that folder's `AGENTS.md` or the skill the loading
  table points to for those files
- Put procedure (steps to follow) in a skill. Put rules (what must or must not
  be true) in `AGENTS.md` or the routed skill
- Put long detail, failure examples, and long API-fact lists in a skill's
  `references/` file and link it from the skill. Keep `SKILL.md` to triggers,
  short rules, short facts, and links
- Put cross-cutting reference docs linked from root rules in `docs/reference/`
  so readers do not load a skill just to read the reason for a root ban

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
without the rule. Group that test under a `describe()` block named after the
invariant it protects. Do not cite the test in the rule. Pure-style rules
(formatting, naming, docs) are exempt. A pure fact with no possible test (for
example "this API returns a table") is allowed when written as a fact, not a
rule.

A banned token (a call that must never appear) needs its one-line entry in
root `AGENTS.md`, its reason in `docs/reference/runtime-bans.md`, and its
`BANNED` entry plus matching line in the `self_test` fixture in
`scripts/check-rules.sh`, with the expected hit count bumped, all in the same
change. `make rules` runs it. Skip the script entries when Selene or LuaLS
already fails `make validate` on the token (`goto`).

When your change adds or edits a rule, check that rule against every function in
the same diff.

## Fences

Fenced code blocks MUST have a language hint. Use `text` for free-form ASCII,
`mermaid` for diagrams, and the real language otherwise (`lua`, `bash`,
`markdown`). CodeRabbit and markdownlint flag bare fences (MD040).

## ADRs

Use `docs/adr/README.md` verbatim; its 4-digit numbering matches this repo. Keep
the `Rejected / superseded alternatives` table and `Changelog`. Changelog rows
contain only the date and change summary.

## GLOSSARY.md

Glossary only, no implementation. Keep only ambiguous and domain-specific terms,
and dedupe overlapping entries. Add overloaded terms as they come up. Not a
spec, scratchpad, or design doc.

## After editing

Run one `prettier --write` call over all changed `.md` files. `make validate`
is not needed for docs-only changes.

---
name: agentic-commands
description: >
  Build, test, validate, rules, and CI commands for this repo. Use when running
  tests, lint, type checks, rule checks, validation, or any Makefile or CI
  command.
---

# Commands

- `make test-file FILE=<path>`: one test file, for the red/green loop
- `make test`: the full suite
- `make rules`: `scripts/check-rules.sh`. Banned calls in production code,
  assertions inside deferred callbacks in tests, a committed `rules-report.md`
- `make validate`: `format`, `luals`, `selene`, `test`, `rules`. Each prints
  `{task}: {exit_code}`. Never redirect its output; it writes its own logs to
  `.local/agentic_{format,luals,selene,test,rules}_output.log`. On failure, read
  a log with `tail -n 10` or `rg "error|warning|fail"`, never in full
- CI (`.github/workflows/pr-check.yml`) runs the same checks on every PR
- More targets: `Makefile`

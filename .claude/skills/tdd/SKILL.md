---
name: tdd
description: Strict TDD micro-cycle with per-step commits. Use when implementing any feature or fix that adds or changes runtime behavior, when the user says TDD, red/green, or test-first, or as the implementation phase of a story or review-fix plan.
user_invocable: true
---

# tdd

Write only 1 test, red state, commit, write minimal code to pass test, green
state, commit, refactor if necessary, green state, commit. REPEAT until done.

For the shape of each test (named values at the top, parameterization,
titles), follow the `test-writing` skill.

## The micro-cycle

1. `test:` write exactly ONE failing test. Run it and confirm RED for the
   right reason. Commit.
2. `feat:` / `fix:` write the minimal code to pass. Full suite GREEN. Commit.
3. `refactor:` only if needed. Full suite GREEN. Commit.
4. Repeat until the scope is done.

## Honest scoping

- Only genuinely NEW runtime behavior gets a red-green cycle.
- Test-file cleanup and behavior-preserving refactors of already-covered code
  are single commits with the suite green. Never invent a fake red test to
  justify one.
- If a supposedly red test passes immediately, the behavior already exists:
  stop, say so, and fold the change into a refactor commit instead.
- A defensive guard only deserves a cycle if you can articulate a real
  production path to the guarded state; state that path in the test (see the
  `test-writing` skill). An unjustifiable guard plus its test is double dead
  weight: drop both.

## Commit rules

- Conventional commit prefixes: `test:` / `feat:` / `fix:` / `refactor:`.
- Full suite green at every green and refactor commit, not just the new test.
- No Claude attribution lines.
- No ticket IDs or acceptance-criteria numbers in code, test files, or test
  names. Test titles state intent ("rejects empty pipeline name"), not process
  references ("AC3"). Repos set up with the `hooks-setup` skill block these at
  commit time.

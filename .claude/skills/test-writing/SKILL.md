---
name: test-writing
description: Test-shape conventions for writing or refactoring tests in any repo. Use when writing new tests, restructuring existing ones, or reviewing test code. Covers named values at the top, intent-stating titles, when to parameterize (and when not to), Vitest and Django unittest idioms, when to write a property test, whole-property distinctness assertions, reachability notes on guard tests, and patterns to avoid.
user_invocable: true
---

# test-writing

Rules for what a single test looks like. The `tdd` skill owns the cycle and
commit rhythm; this skill owns the shape of the tests themselves.

## Named values at the top

Every literal a test uses (timestamps, ids, expected strings, status codes)
is a named constant at the start of the test body, never inline in calls or
assertions. The reader sees the inputs and expectations at a glance before
the act and assert phases.

```python
first_poll_time = "2025-06-01T10:00:00Z"
expected_code = "SOLUTION_NOT_FOUND"
```

In a parameterized test, the case table plays this role: the row IS the
named data. Do not duplicate row values into extra constants inside the body.

**Prefer the production constant over a retyped literal.** When the code
under test already exposes a public constant for a value (label keys, error
codes, header names, setting names), import and use that constant in the
test; do not retype the raw string. Importing a named constant satisfies the
named-values rule. Then write exactly ONE dedicated contract test that pins
the constant's raw literal value:

```python
self.assertEqual(LABEL_USER_ID, "app.example.com/user-id")
```

so an accidental change to the constant still fails somewhere, without every
other test duplicating the string.

## Titles state intent

Test titles describe the behavior ("rejects empty pipeline name"), never
process references (ticket IDs, acceptance-criteria numbers, sequence
markers). Same rule as the `tdd` skill's commit rules.

## Parameterize homogeneous cases

As soon as 2 tests exercise the same code path with only data varying, merge
them into one parameterized test over a case table.

Vitest:

```typescript
it.each([
  { wireStatus: 'COMPLETED', tone: 'success', labelKey: 'succeeded' },
  { wireStatus: 'FAILED', tone: 'error', labelKey: 'failed' },
])('maps a $wireStatus status to the $tone tone', ({ wireStatus, tone, labelKey }) => {
  expect(runStatusView(wireStatus)).toEqual({ tone, labelKey, fallbackLabel: null })
})
```

Rows are objects, and the title interpolates row fields (`$field`) so every
case reports under its own readable name. When the raw values do not make a
readable title, give each row a `label` field and use it in the title.

Django (stdlib unittest via `manage.py test`, not pytest):

```python
cases = [
    ("completed run", "COMPLETED", "success"),
    ("failed run", "FAILED", "error"),
]
for label, wire_status, expected_tone in cases:
    with self.subTest(label):
        self.assertEqual(run_status_view(wire_status).tone, expected_tone)
```

`subTest` keeps each row independently reported: one failing row does not
hide the others.

## When NOT to parameterize

Keep a case as its own named test when:

- it needs distinct setup or teardown from its siblings
- it documents a distinct quirk or edge semantic, not another row of the
  same mapping (a prototype-collision input, a deleted-resource fallback)
- the row would need a comment to be understood

A table where you cannot name each row is a smell: split it back into
standalone tests.

## Reach for a property

Before you close a cycle on pure logic (a value object, a parser or
encoder, a conversion, a calculation, a state machine), ask whether one of
these holds for every input, not just the ones you picked:

- a round trip: decoding what was encoded, or parsing what was written,
  gives back the input
- an invariant: something stays true after any sequence of operations (a
  total balances, a size stays under its cap, an order is kept)
- a reference model: a simpler, obviously correct version (a plain list, a
  brute-force loop) that the real code must agree with
- an input that must not matter: the result is the same however the input
  is split, ordered or nested

If one does, write it as a property test (StreamData in Elixir, fast-check
in TypeScript, Hypothesis in Python) beside the examples: the examples pin
the cases you thought of, the property finds the ones you did not. The
generator plays the role of the named values at the top, so name it and
keep its bounds next to the rule they come from. Skip the property when the
code only delegates to a single call.

## Assert the whole property

When a test exists to prove two things coexist without colliding, assert
distinctness on every axis that must differ: not just the visible one
(display name) but the underlying ones too (storage key, primary key,
target row). Asserting a proxy for the property (the names differ) while
the substance (the stored objects) could still collide is the most common
shape of a hollow green test.

## Guard tests state reachability

A test that exercises a defensive guard (early return on a "shouldn't
happen" state) must say how that state arises in production: in the test
docstring or a one-line comment ("submission can fail after the row is
created, leaving no workflow name"). If you cannot articulate a real path
to the state, question the guard itself instead of testing it; the `tdd`
skill's honest-scoping rules own that decision.

## Patterns to avoid

- No `if` or branching in a test body: a test asserts one path, always.
- No loops except the parameterization idioms and property tests above.
- No shared mutable state between cases; each test builds what it needs.
- No inline magic literals (see named values above).
- One behavior per test: if the title needs "and", split it, or turn the
  variants into table rows.

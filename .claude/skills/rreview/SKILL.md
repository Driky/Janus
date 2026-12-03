---
name: rreview
description: Augmented code-review. Use when reviewing pull requests, examining code changes, or providing feedback on code quality. Covers security, performance, testing, and design review.
user_invocable: true
---

# rreview

Augmented code-review wrapper. It runs the built-in `code-review` skill with
whatever the user passed, then applies the extended checklist below on top of
the result.
Do not leave comment on the PR. Bypass sandbox to use gh integration.
The goal is risk reduction, not perfect code

## How to run

1. Invoke the built-in `code-review` skill via the Skill tool, passing along
   verbatim whatever content came in the `/rreview` arguments (PR number, URL,
   diff scope, file paths, or free-text instructions). If no arguments were
   given, invoke `code-review` with no arguments. The skill is named
   `code-review`, not `review`; do not guess at another name if it is missing,
   say so and fall back to step 2's manual path.
2. Babysit the `code-review` run; do not assume it will finish on its own. It runs
   as a background forked agent that spawns finder sessions (named like
   `jr-finder-*`), and there is a known failure mode: the finders' completion
   and idle notifications are delivered to the main session instead of the
   fork, so the fork stalls forever "waiting for finders". Handle it like this:
   - While waiting, use the time to do the independent checklist pass
     (step 4) and draft the artifact.
   - Idle notifications from `jr-finder-*` sessions arriving in the main
     session mean the finders are done, not that work is pending. Take no
     action on the pings themselves.
   - If the review agent stops with a result saying it is waiting on finders
     or subagents, it is stalled. Resume it immediately with SendMessage:
     tell it the finder sessions have gone idle, their notifications were
     routed to the main session, and it must collect the findings it already
     has, run its verification phase, and report now instead of waiting.
   - If it stalls again after two such nudges, stop waiting: finish the
     review yourself in this session using the checklist below plus a normal
     correctness pass over the full diff, and state in the summary that the
     built-in `code-review` pass was abandoned because it stalled.
3. Once `code-review` completes, fold its verified findings into the feedback.
4. Review the same changes again through the additional checklist below and
   fold any new findings into the feedback.
5. Write the review-comments artifact described below to a temporary markdown
   file, then give the user its path along with the in-chat summary.

## Review Checklist

### Identifying Problems

Look for these issues in code changes:

- **Runtime errors**: Potential exceptions, null pointer issues, out-of-bounds access
- **Performance**: Unbounded O(n²) operations, N+1 queries (including loops over non-ORM sequences, such as listed storage objects, that issue per-iteration queries), unnecessary allocations
- **Atomicity**: multi-write operations (several rows, objects, or files) that neither run in a transaction nor document why partial completion is safe (see the `code-writing` skill)
- **Silent degradation**: except-and-continue (skip, fallback, early return) without a log line naming what was skipped and why
- **Namespace collisions**: when code creates a named entity, check the uniqueness rule covers every entity type sharing that namespace (a folder name against sibling file names, not just sibling folders)
- **Side effects**: Unintended behavioral changes affecting other components
- **Backwards compatibility**: Breaking API changes without migration path
- **ORM queries**: Complex Django ORM with unexpected query performance
- **Security vulnerabilities**: Injection, XSS, access control gaps, secrets exposure
- **Magic values**: check for magic values that could be constant or type/class
- **Duplication**: before creating a code unit (class/function/utility/test) check if something already exist. Sometime an existing private or localized unit might need to become its own thing to be shared.

### Design Assessment

- Do component interactions make logical sense?
- Does the change align with existing project architecture?
- Are there conflicts with current requirements or goals?
- Do sibling functions for parallel concepts (workflow vs step, list vs
  detail, create vs update) share the same naming pattern and return type?
  Flag asymmetric shapes unless the docstring says the asymmetry is
  deliberate (see the `code-writing` skill).
- Flag regex parsing or string re-composition of internally generated paths
  or keys: ask whether the writer could persist the value or share one
  builder function with the reader (see "Record, don't reconstruct" in the
  `code-writing` skill).

### Test Coverage

Every PR should have appropriate test coverage:

- Functional tests for business logic
- Integration tests for component interactions
- End-to-end tests for critical user paths

Verify tests cover actual requirements and edge cases. Avoid excessive branching or looping in test code; the parameterization idioms (`it.each`, `subTest`) are the sanctioned exception, see the `test-writing` skill.

Flag tests that retype a public constant's value (label keys, error codes,
header names) instead of importing the constant; the raw literal belongs in
exactly one contract test that pins the constant's value (see the
`test-writing` skill).

Flag collision or coexistence tests that assert distinctness on only the
visible axis (display name) while the underlying ones (storage key, primary
key, target row) could still collide (see "Assert the whole property" in
the `test-writing` skill).

### Long-Term Impact

Flag for senior engineer review when changes involve:

- Database schema modifications
- API contract changes
- New framework or library adoption
- Performance-critical code paths
- Security-sensitive functionality

## Review Comments Artifact

Every rreview run ends by writing a temporary markdown file containing draft
review comments for all findings, ready to paste onto the PR. Save it in the
session scratchpad directory as `pr<number>-review-comments.md` (or a similarly
descriptive name when reviewing something other than a PR), and give the user
the full path. Never post the comments to GitHub.

Structure:

- Title line naming the PR and stating the comments are drafts, not posted
- Findings grouped by severity (e.g. "Should fix", "Design and duplication",
  "Minor"), numbered, each with a `**File:** path:line` line followed by the
  draft comment as plain paragraphs
- A closing "Checked and cleared (no comment needed)" section listing what was
  verified and found fine

Formatting rules for the file:

- Plain paragraphs only: never prefix comment lines with `> ` blockquotes
- No em-dash or other AI-typography tics (arrow chains, decorative emoji,
  hedging filler); use commas, colons, or parentheses instead
- Comments follow the tone guidelines below and must stand alone when pasted

## Feedback Guidelines

### Tone

- Be polite and empathetic
- Provide actionable suggestions, not vague criticism
- Phrase as questions when uncertain: "Have you considered...?"

## Common Patterns to Flag

### Python/Django

```python
# Bad: N+1 query
for user in users:
    print(user.profile.name)  # Separate query per user

# Good: Prefetch related
users = User.objects.prefetch_related('profile')
```

### TypeScript/React

```typescript
// Bad: Missing dependency in useEffect
useEffect(() => {
  fetchData(userId);
}, []);  // userId not in deps

// Good: Include all dependencies
useEffect(() => {
  fetchData(userId);
}, [userId]);
```

### Security

```python
# Bad: SQL injection risk
cursor.execute(f"SELECT * FROM users WHERE id = {user_id}")

# Good: Parameterized query
cursor.execute("SELECT * FROM users WHERE id = %s", [user_id])
```

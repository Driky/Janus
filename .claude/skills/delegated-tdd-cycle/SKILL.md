---
name: delegated-tdd-cycle
description: Run implementation, review, and review fixes as delegated subagents with a capped review loop. Use as the build phase of any ticket once a branch and worktree exist, when asked to implement something with a sub agent, or when a story skill hands off to implementation. Covers the briefing contract subagents need, the rreview delegation and its stall escape hatch, and the user decision round between review and fixes.
user_invocable: true
---

# delegated-tdd-cycle

The build phase of a change, run through subagents instead of in the main session. Implementation, review, and fixes each get their own agent; the decision of what to fix stays with the user, in the main session.

## Preconditions

This skill does not create branches, worktrees, or pull requests. Before invoking it the caller must have: the scope of work (spec, story, or fix plan), an existing worktree with the feature branch checked out, per-worktree dependencies installed, git hooks in place, and the test command for the repo. If any of those is missing, stop and get it. The `branch-setup` skill covers the branch, worktree, and hooks part.

In cloud sessions (`CLAUDE_CODE_REMOTE` is set) there is no worktree: `<worktree>` and `<primary clone>` are the same path, the session's own clone with the feature branch checked out. In the brief, fill both with that path and drop the "never run git in the primary clone" sentence, which does not apply there.

## Model

Every Agent call in this skill passes `model: "opus"` unless the user named a different model for this change. Never inherit the main session's model by leaving the parameter unset. State the model used in the hand-back.

## The briefing contract

Subagents inherit nothing: not the loaded skills, not the CLAUDE.md files, not the conversation. A brief that says "follow the TDD skill" produces an agent that does not follow the TDD skill. Every brief in this skill starts with the same block, filled in for the repo at hand.

**Read these before doing anything, in this order:**

- `~/.claude/CLAUDE.md` if it exists
- `<primary clone>/CLAUDE.md` if it exists
- `<worktree>/CLAUDE.md` if it exists and differs from the above
- `<worktree>/.claude/skills/tdd/SKILL.md`
- `<worktree>/.claude/skills/test-writing/SKILL.md`
- `<worktree>/.claude/skills/code-writing/SKILL.md`
- `<worktree>/.claude/skills/claude-formatting/SKILL.md`
- `<worktree>/.claude/skills/<language>-writing/SKILL.md` if it exists for the repo's language

**Where you work:** the worktree at `<absolute path>`, on branch `<branch>`. Every git command uses `git -C <worktree>`. Never run git in the primary clone at `<primary clone path>`: it stays on the parent branch and other sessions may be using it.

**Test command:** `<command>`, run from inside the worktree.

**Rules restated inline** (the read list above is the source of truth; these are here so a skipped read still cannot produce a wrong commit):

- One test per red-green cycle. Never write a feature's tests up front.
- A commit per step, conventional prefix: `test:` red, `feat:` or `fix:` green, `refactor:` green.
- Full suite green at every green and refactor commit. The only failure ever allowed at commit time is the cycle's own new test in its red commit.
- Honest scoping: only genuinely new runtime behavior gets a red test. A behavior-preserving refactor of covered code is one green commit. If a supposedly red test passes immediately, stop and say so instead of inventing a failure.
- No ticket IDs, story IDs, or acceptance-criteria numbers anywhere in source, test files, or test names. The repo's pre-commit hook and the Claude commit guard both block them. Test titles state intent ("rejects empty pipeline name"), not process.
- No Claude attribution in commit messages. No em-dashes in commit messages, code, or reports; the pre-commit hook blocks em and en dashes in staged lines.

**When you hit a question, do not guess and do not pick a default.** Stop, commit what is already green, and return with the question stated. The user answers questions, not you.

**Return** the report shape named in your section below, as your final output.

## 1. Implementation agent

One agent, `general-purpose`, left in the background so the user can interject while it works. Never run two agents against the same worktree at once: everything in this skill is serial.

Brief: the contract block above, then the full scope of work verbatim (paste the spec, do not summarize it), then the answers to any clarification the user already gave.

Required report:

- One row per red-green cycle: test title, the commit SHAs for its red, green, and refactor steps.
- Final suite result, pasted, not paraphrased.
- Anything in the scope it did not build, and why.
- Any question it stopped on.
- Files touched.

If it returns with a question, run it through the `question-protocol` skill in the main session, then send the answer back to the same agent with `SendMessage` so it keeps its context. Do not start a fresh agent for an answered question.

## 2. Review agent

One agent, `general-purpose`, background. Its whole job is to invoke the `rreview` skill over the branch diff and report. It fixes nothing and posts nothing to GitHub.

Brief: the contract block, plus:

- Invoke the `rreview` skill on the diff scope `<parent>..<branch>`, run from inside the worktree.
- `rreview` delegates part of the pass to the built-in review skill, which fans out to background finder agents and has a documented stall mode: the finders' completion notifications get routed away from the session that is waiting on them. Nudge a stalled review at most twice as `rreview` describes. After the second nudge, abandon that pass, complete the review yourself against the `rreview` checklist plus a correctness pass over the full diff, and say in the report that the built-in pass was abandoned.
- Report findings grouped by severity, each with `file:line`, what is wrong, and what fixing it would take. Include the path of the review-comments artifact `rreview` writes.
- Do not change any file. Do not comment on GitHub.

**Escape hatch for the main session:** if the agent comes back saying it is still waiting on subagents, or comes back empty, treat the round as failed and redo the review in the main session by invoking `rreview` directly. The stall recovery in `rreview` depends on notifications that reach the main session, so the main session is the only place it reliably works.

## 3. Decision round

The main session, with the user, using the `question-protocol` skill. This never goes to an agent.

Print the full numbered list of findings first, severity and cost per finding, then ask one by one. Each question offers at minimum "fix now", "skip", and "not a real finding". Record the skips: they get passed to the round-2 review so it does not re-raise them.

## 4. Fix agent

One agent, `general-purpose`, background. Brief: the contract block, then the accepted findings verbatim with the user's decision on each, then the rejected findings under an explicit "do not touch these, the user decided against them" heading.

Honest scoping applies to fixes exactly as it does to features: a fix that changes runtime behavior gets a red test first, a fix that only restructures covered code is one green commit.

Required report, and the round is not done without it:

| Finding | Disposition | Commit | Cycle |
|---------|-------------|--------|-------|

One row per accepted finding: the commit SHA that addressed it, and whether it took a red-green cycle or was a covered refactor. Plus the final suite result pasted in full. A finding with no row, or a row with no SHA, is an unfixed finding and must be reported as such rather than quietly dropped.

## 5. Round two, then stop

Re-run the review agent over the full branch diff, told which findings the user rejected in round 1 and that those are settled. Two outcomes:

- Clean, or only findings the user already rejected: done.
- New actionable findings: one more decision round, one more fix agent, then stop regardless of what a third review would say.

Two review rounds is the cap. Whatever is still open after the second fix agent gets reported to the user as known-open findings, named individually, and the decision to keep going is theirs.

## 6. Hand back

Return to the caller: the commit range, the final suite result, the model the agents ran on, and the findings ledger split into fixed, rejected, and known-open. The caller pushes and opens the pull request; this skill does neither.

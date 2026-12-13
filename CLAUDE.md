# CLAUDE.md

Before working on an issue, read `docs/design.md`, starting with the section its "Design ref" names; `docs/slicing.md` explains how the issues were cut.

Use the vocabulary of `GLOSSARY.md`, in the meanings it gives, in code, docs and conversation.

## Working together

- Don't flatter me. Be nice, but very honest. Tell me something I need to know even if I don't want to hear it.
- Push back when something seems wrong. Don't just agree with mistakes.
- Never lower the scope of the work unless I explicitly ask for it. Don't skip, stub, defer, or simplify away any part of the task on your own.
- When two solutions to a problem are equivalent in function and quality, favour correctness over consistency: for example a contract that describes exactly what an operation accepts over a rule applied the same way everywhere.

## Agent skills

### Issue tracker

Issues live in GitHub Issues for `Driky/Janus`, via the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Domain docs

Single-context: `GLOSSARY.md` at the root, `docs/design.md` as the spec, decisions in `docs/adr/`. See `docs/agents/domain.md`.

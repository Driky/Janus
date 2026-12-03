---
name: code-writing
description: Language-agnostic design rules for writing production code in any repo. Use when writing or refactoring functions, modules, or APIs in any language. Covers symmetric shapes for sibling functions at parallel scopes, boundary and state rules (record don't reconstruct, atomic multi-writes, logged degraded paths, structured inputs), and local readability (narrowest types, simple interpolation slots, hoisted invariant work). Language-specific idioms live in the per-language skills (python-writing, typescript-writing, go-writing) when they exist.
user_invocable: true
---

# code-writing

Design rules that hold in every language. The per-language skills
(`python-writing`, `typescript-writing`, `go-writing`) own idiom-specific
rules; this skill owns the shapes that stay the same regardless of syntax.

## Symmetric APIs for parallel concepts

When a module exposes functions for the same operation at parallel scopes
(workflow vs step, list vs detail, create vs update), give them a symmetric
shape:

- same naming pattern (`build_workflow_metadata` / `build_step_metadata`,
  not `build_workflow_metadata` / `build_step_labels`)
- same parameter style
- same return type, even if one scope's extra dimension is empty today
  (return the full metadata object with empty annotations, not a bare
  label dict)

Call sites can then treat scopes uniformly, and the empty dimension gaining
content later is a body change, not a signature migration.

If you deliberately break symmetry, say why in the docstring; an
undocumented asymmetry reads as an oversight and attracts review comments.

## Boundaries and state

### Record, don't reconstruct

When code A generates a path, key, or identifier that code B will later
need, do not have B re-derive or regex-parse A's format. Either persist the
generated value where B can read it (a column, a metadata field), or make
both sides call one shared builder function that owns the format. A regex
that parses a string your own system composed is a red flag: the format is
now an implicit contract duplicated in two places, and a change to the
writer silently breaks the reader. If persisting is out of scope (for
example the value is only resolved later by an external system), at minimum
centralize composition and parsing in one module and say in the PR why
persistence was deferred.

### Multi-write operations are all-or-nothing

A function that performs several dependent writes (rows, objects, files)
must either run atomically or state in its docstring why partial completion
is safe. Default to the platform's transaction primitive (Django: wrap the
write sequence in `transaction.atomic()`). When a write crosses systems
that share no transaction (database plus object storage), order the steps
so the cheap-to-orphan side goes first, and add compensation on failure.
"It probably won't be interrupted" is not a design.

### Degraded paths get logged

Catching an exception and continuing (skip an item, fall back to a default,
return early) is sometimes right, but never silently. Every swallowed
exception gets a log line at warning level (or info for genuinely expected
races) naming what was skipped and why. In Python, that means a
module-level `logging.getLogger(__name__)` logger; never `print()`. A bare
`continue` or `pass` in an except block is a bug report waiting to be
undiagnosable.

### Boundary inputs that encode structure

When a parameter is a decomposed form of something with a canonical joined
syntax (path parts, key segments, header name/value pairs), either accept
the joined form and split it yourself, or validate each part cannot contain
the separator. An unvalidated parts list silently accepts `["a/b"]` and
produces a structure the joined form could never express.

## Local readability

### Narrowest type that states intent

Give a variable the narrowest type its reads justify. A counter that is
only ever compared to zero is a boolean; a list built only to check
emptiness is a boolean; a dict used only for membership is a set. The type
of a local is documentation of how it will be used.

### Keep interpolation slots simple

Interpolation slots (Python f-strings, TypeScript template literals) hold
plain names or simple attribute access. Function calls, conditionals, or
anything with its own quoting goes into a named local first; the name
documents what the slot means and the string reads left to right.

### Hoist invariant work

Inside a loop, anything whose value depends on less than the full loop
variable gets computed outside the loop, or once per coarser key via a
small dict cache. Database and network calls inside loops get this scrutiny
first: ask "what does this call actually vary on?" If one such value in the
function is already precomputed (an `_x_by_step` map), every sibling value
with the same key granularity gets the same treatment; a half-hoisted
function attracts exactly this review comment.

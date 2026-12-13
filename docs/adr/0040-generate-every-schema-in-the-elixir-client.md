# 0040. The Elixir client adds a generation step that makes every component schema reachable

Date: 2026-12-05 · Status: Accepted

## Context

`oapi_generator` only generates schemas an operation uses, and the domain event schemas are used by no ordinary operation. When the envelope was defined, nothing used it at all: the stream endpoint was a later story (#27).

## Decision

`packages/client_ex` adds a generation step that makes every component schema reachable and writes the `DomainEvent` union and its type-to-module mapping from the discriminator (see `packages/README.md`).

The step (`mix client.gen`, #27):

1. writes a supplemental spec into `_build`, with one synthetic operation per component schema under a reserved path, supplemental descriptions being oapi_generator's documented way to fill gaps in a description;
2. runs oapi_generator with a custom processor that files those operations under a reserved module, which is never written;
3. writes the `DomainEvent` union module, with a map from type to module, from the discriminator.

It renders into a staging folder and replaces `lib/generated` only on success, and a malformed mapping, a missing target, a `oneOf` that disagrees with its mapping or a variant without a required `type` fails loudly, naming the schema (#27). It is built on public oapi_generator APIs only, with no fork (#27).

## Consequences

- The bot gets typed structs for every domain event, covered by the drift check. A throwaway variant, added then reverted, flowed through `mix api.gen` into the spec, the Elixir structs and the TypeScript union with no hand edit (#27).
- The step is ours to maintain beside the generator: about 18 tests' worth of generator code, the decision of the story with the most maintenance weight (#27). If oapi_generator gains a "generate all schemas" option, most of it can go (#27).
- It stays needed once an operation references `DomainEvent`, for any schema no operation uses (#27).
- oapi_generator became a dev and test dependency of `packages/client_ex`, so the step is tested; the bot does not pull it in (#27, `packages/README.md`).

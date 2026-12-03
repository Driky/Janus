---
name: ddd
description: Domain Driven Design guidance for Go, Elixir and Python backend codebases. Use when writing or modifying domain logic to choose the right building block (value object, entity, aggregate, domain service, repository, application service, domain event) and keep the ubiquitous language consistent. Make sure to use this skill whenever you design or change entities, value objects, aggregates, repositories, domain or application services, domain events, event handlers, outboxes, layer boundaries or architecture tests in any of these three languages, or when the user mentions DDD, bounded contexts, invariants or ubiquitous language, even if they don't say "DDD". Not for TypeScript or frontend code, scripts, configuration or infrastructure-only changes.
---

# Domain Driven Design

<!-- Adapted from the swamp-club/swamp `ddd` skill (AGPLv3, https://github.com/swamp-club/swamp/tree/main/.claude/skills/ddd).
     Domain event dispatch rules adapted from Petar Ivanov, "Domain Events Are Easy. Until One Fails Silently."
     (https://petarivanov.tech/blog/domain-events-production-failures-nodejs-typescript/).
     Keep this skill private unless the AGPL implications are dealt with. -->

Apply these patterns when implementing domain logic in Go, Elixir or Python
backend code.

## Building Block Selection

Choose the appropriate type based on these criteria:

| Type                    | Identity                 | Mutability              | When to Use                                                                                                                                              |
| ----------------------- | ------------------------ | ----------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Value Object**        | None (equality by value) | Immutable               | Measurements, descriptions, identifiers, money, dates, addresses                                                                                         |
| **Entity**              | Has unique ID            | Changes over its life   | Things with lifecycle, tracked over time, referenced by ID                                                                                               |
| **Aggregate**           | Root entity + children   | Root controls mutations | Consistency boundary, transactional unit, enforce invariants                                                                                             |
| **Domain Service**      | None                     | Stateless               | Operations spanning multiple aggregates, external integrations                                                                                           |
| **Repository**          | None                     | Stateless               | Persistence abstraction for aggregates only                                                                                                              |
| **Application Service** | None                     | Stateless               | Orchestrate domain objects for a use case; own the transaction boundary; dispatch domain events after commit; return results or stream progress events |
| **Domain Event**        | Event ID                 | Immutable               | A business fact that already happened (past tense), fanned out to independent side effects                                                              |

"Changes over its life" means the entity's state evolves. In Elixir and in
immutable styles elsewhere, a change returns a new value with the same identity
instead of mutating in place; the building block is the same.

### Quick Decision Flow

```
Does it have a unique identity that matters?
├─ No → Value Object
└─ Yes → Does it enforce invariants over child objects?
         ├─ Yes → Aggregate Root
         └─ No → Entity (likely part of an aggregate)

Does it orchestrate multiple domain objects for a use case?
└─ Yes → Application Service (lives in the application layer, not the domain)

Does one business fact trigger several independent side effects?
└─ Yes → Domain Event + handlers (see Domain Events below)
```

### Layers

- **Domain**: value objects, entities, aggregates, domain services, domain
  events, repository *interfaces*. Imports nothing from the other layers and
  knows nothing about storage, transport or frameworks.
- **Application**: application services (one per use case), the event bus
  wiring, transaction / unit-of-work boundaries. Name the folder or namespace
  to avoid framework clashes (Elixir uses `MyApp.UseCases` because
  `MyApp.Application` is the OTP application module).
- **Infrastructure**: repository implementations, outbox relay, gateways to
  external systems, event handlers that call those gateways.
- **Interface**: the entry points through which the outside world drives use
  cases, whatever form they take in this codebase: REST or GraphQL controllers,
  websocket channels, server-rendered views (LiveView, Django templates), CLI
  commands, job and message consumers (Oban workers, Celery tasks). They parse
  input, call an application service and render or serialize the result. When
  the user interface is a separate project (Svelte, React, Tauri, a mobile
  app), it is outside this codebase and outside the layer rules; the backend's
  interface layer is then only its API adapters, and the API shape is a
  contract with that project (see below).
- **Composition root**: the one place that builds infrastructure and wires it
  into application services and the event bus (`cmd/server/main.go`, a wiring
  module started by the OTP application, Django `apps.py` `ready()`). It may
  import every layer and is exempt from the rules below.

Dependencies point inward. A module may import its own layer and the layers
listed here, nothing else:

| Layer          | May import                          |
| -------------- | ----------------------------------- |
| Domain         | nothing (standard library only)     |
| Application    | domain                              |
| Infrastructure | domain, application                 |
| Interface      | application, domain                 |

Interface code may use domain types (IDs, value objects, domain errors to map
to status codes) but never reaches infrastructure directly: it gets
repositories and gateways through the application service's dependencies.

**API responses are contracts, not domain objects.** Map domain objects to
explicit request and response shapes (DTOs, serializers, JSON views) in the
interface layer instead of serializing aggregates directly (for example,
deriving a JSON encoder on a domain struct). The same reasoning as integration
events applies: once a separate client project consumes the shape, changing it
is a breaking change, so version it and keep it independent of the domain's
internal structure.
Frameworks belong to the outer layers, so the domain also must not import
persistence or web libraries (the Python Django-pragmatic style is the one
documented exception).

Each language reference shows where these layers usually sit in that
ecosystem's project layout.

## Language Patterns

Read only the files for the language you are working in. Each `patterns.md`
uses the same booking example (Money, Booking, Trip, PricingService,
BookingRepository, confirm booking, BookingConfirmed), so the shapes line up
across languages. Each `testing.md` has the templates for the tests required
below.

| Language   | Patterns                                                         | Testing                                                        |
| ---------- | ---------------------------------------------------------------- | -------------------------------------------------------------- |
| Go         | [references/go/patterns.md](references/go/patterns.md)                 | [references/go/testing.md](references/go/testing.md)                 |
| Elixir     | [references/elixir/patterns.md](references/elixir/patterns.md)         | [references/elixir/testing.md](references/elixir/testing.md)         |
| Python     | [references/python/patterns.md](references/python/patterns.md)         | [references/python/testing.md](references/python/testing.md)         |

The examples use the newest stable syntax. Each `patterns.md` ends with a
**Fallbacks** section for older versions still in use; check the project's
pinned version (`package.json` / `tsconfig.json`, `go.mod`, `mix.exs`,
`pyproject.toml` / Dockerfile) before copying and apply the fallback if needed.

Errors follow each language's idiom: Go returns `error`, Elixir returns `{:ok, value}` / `{:error, reason}` (with `!` variants for trusted
input), Python raises domain exceptions. Use a dedicated domain error type in
every language so callers can tell a rejected business rule from a bug.

## Ubiquitous Language

Update the project's ubiquitous language glossary when:

- **New domain concept** introduced (add term + definition)
- **Meaning clarified** through discussion (refine definition)
- **Naming conflicts** discovered (resolve and document)
- **Bounded context boundary** identified (note context for term)

Location: Document terms in code via types/interfaces/structs/modules. Add
non-obvious terms to project documentation.

### Naming Rules

- Use domain expert terminology, not technical jargon
- Prefer nouns for entities/value objects: `Booking`, `Money`, `Trip`
- Prefer verbs or roles for domain services: `PricingService`, `SeatAllocator`
- Name aggregates by their root: `Trip` (not `TripAggregate`)
- Name domain events in the past tense: `BookingConfirmed`, `PaymentDeclined`

## Domain Events

A domain event records a business fact that already happened. The aggregate
records it while it changes state; the application service dispatches it to
handlers, one handler per side effect, wired once at a composition root. That
turns "confirm the booking, then send the email, create the invoice, ping
Slack and track analytics" into one state change plus independent handlers.

Recording events is the easy part. Dispatching them is where production
failures hide, so follow these rules:

1. **Give every event an `eventId` and `occurredAt`.** The ID lets a handler
   tell a retry from a new event, which is what makes handlers safe to rerun.
2. **Carry IDs and plain facts in the payload**, never the aggregate or an ORM
   object. A handler must not be able to mutate the aggregate it reacts to.
3. **Dispatch after commit, never during the transaction.** Collect events
   while the unit of work runs and dispatch them only once it has committed. An
   event dispatched mid-transaction announces a fact that a rollback can erase
   (an invoice for a booking that was never confirmed).
4. **Never let a handler failure disappear.** The bus runs every handler, does
   not let one failure stop the others or fail the use case, and logs each
   failure with the event type, event ID and handler name (plus a metric or
   alert). Name handlers so the log says which one broke. "Settle all"
   primitives (`asyncio.gather(return_exceptions=True)`,
   `Task.yield_many`, Go goroutines whose errors you collect) never raise on
   their own: you must walk their results, and a panic or synchronous throw
   inside a handler must be turned into a failed result, not a crash.
5. **In-process dispatch is best effort.** A crash between commit and dispatch
   (deploy, OOM kill) loses the event, and no in-process pattern fixes that. If
   a side effect must survive a crash, write an **outbox** row (or enqueue a job
   in a database-backed queue) in the *same transaction* as the state change,
   and let a separate relay deliver it. Keep handlers idempotent either way.
   **Classify every side effect explicitly, in code, where handlers are
   wired**: durable (outbox or same-transaction job) or best effort
   (in-process, after commit). A must-happen effect that silently lands on the
   in-process bus is the bug this rule exists to prevent, so the
   classification must be visible in one place, not implied by comments.
   Stores outside the database transaction cannot replace an outbox: process
   state, ETS, DETS, Redis or a local file is written either before the commit
   (announcing a fact a rollback can erase) or after it (leaving the same crash
   window), and local disk often disappears on redeploy.
   The relay must not hold a transaction or row lock while it calls the
   outside world: claim a batch (`FOR UPDATE SKIP LOCKED`, or mark rows as
   claimed with a lease), commit, deliver, then mark each row sent in its own
   short transaction. The same goes for use cases: a lock held across a
   payment or HTTP call ties up a connection for as long as the remote side
   takes, so give that call a short timeout or move it outside the lock with
   an idempotency key.
6. **Events decouple code, not runtime.** Awaited handlers add their latency to
   the request; fire-and-forget removes the latency but widens the crash window
   and may never run on serverless platforms. Every outbound call in a handler
   needs a timeout.
7. **Domain event vs integration event.** A domain event stays inside one
   service and can change freely. Once an event leaves the process (outbox,
   broker) for other services to consume, it is an **integration event**: its
   shape is a versioned contract (`booking.confirmed.v1`). Map domain events to
   integration events explicitly; don't publish domain events as-is.
8. **Handlers run in any order.** Two steps that must run in sequence belong in
   one handler.

**When to use events**: one fact fans out into a growing list of independent
side effects, and a side-effect failure must not fail the operation. **When not
to**: the "side effect" is the operation's real job (reserving seats is part of
confirming a booking, so it stays inside the transaction), or the app is so
small that the indirection costs more than it saves.

## Notification Events

Application services stream typed progress events so callers (CLI, HTTP
streaming, UI) can report status without coupling deep domain code to
presentation. This is separate from domain events: notification events describe
progress of *this call*; domain events describe facts other parts of the system
react to.

| Language   | Application service returns                                                                     |
| ---------- | ----------------------------------------------------------------------------------------------- |
| Go         | `iter.Seq2[Event, error]`                                                                       |
| Elixir     | an `Enumerable.t()` built with `Stream`                                                         |
| Python     | a sync generator in sync codebases (Django, Celery), an async generator in asyncio codebases |

### Callback Threading Pattern

Deep domain code emits topology-agnostic events through an `onEvent` callback.
Each orchestration layer wraps the callback to attach its own context (which
step triggered the event) before re-emitting upward. In the booking example:
`PaymentEvent → ConfirmationStepEvent → ConfirmBookingEvent`. Each layer stays
ignorant of the layers above it.

### Discriminant Conventions

- Use `kind` for stream/notification events (application service output,
  progress updates).
- Use `type` for domain events (`BookingConfirmed`) and domain-level callback
  events (`PaymentEvent`).

Each language expresses the discriminant its own way (string literal union,
sealed interface, tagged tuple or struct, dataclass union); the references show
how.

## Testing by Building Block

When you create or modify a building block, include the test types below
alongside the unit test. See the language's `testing.md` for templates.

| Building Block          | Required Beyond Unit Tests                                                                                                                                              |
| ----------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Value Object**        | Property test: round-trip serialization, equality symmetry, factory rejects invalid inputs across random inputs                                                         |
| **Entity**              | Property test: state-transition invariants hold across random mutation sequences                                                                                         |
| **Aggregate**           | Property test: aggregate invariants hold after random command sequences. Integration test when it wires multiple repositories                                            |
| **Domain Service**      | Property test when it transforms or computes across value objects. Integration test when it orchestrates multiple aggregates                                             |
| **Repository**          | Integration test against the real store when it maps between domain objects and persistence models; round-trip `save` then `findById` returns an equal aggregate       |
| **Application Service** | Integration test wiring real dependencies (temporary database or filesystem, in-memory event bus, port-0 fake servers). Assert no events dispatch when the transaction rolls back |
| **Event Bus / Handlers** | Unit test: a failing handler does not stop the others and is logged with event ID and handler name. Handler test: processing the same `eventId` twice has one effect     |
| **Layer boundaries**    | Ratchet test (architectural fitness rule): every import edge between layers follows the dependency table; the set of violations equals a pinned list that can only shrink |

### When to skip

A property test adds no value when the function under test is a trivial
delegation (e.g. a repository method that calls a single store method). Use
judgement — the goal is to cover invariants that unit tests can't exhaust, not
to hit a ratio.

### Ratchet test

The ratchet test enforces the dependency direction in a codebase that already
breaks it. It is the executable form of the layer table above:

1. Map every module to a layer by its path or namespace. List the composition
   root (and anything else deliberately outside the layers) as exempt; test
   code is skipped.
2. Collect every import edge in the codebase, not only those leaving the
   domain. An edge from one layer to another is a violation unless the table
   allows it (application → infrastructure, interface → infrastructure and
   domain → anything are the usual offenders). Domain imports of persistence or
   web frameworks are violations too.
3. Assert the set of violations *equals* a pinned list of known ones. A new
   violation fails the test; a fixed violation also fails until it is removed
   from the list, so the list can only shrink.

Add it when you create the layers, and extend the layer map whenever you add a
package, folder or namespace: an unmapped production module is a hole in the
rule, so make the test fail on one rather than skip it silently.

## Anti-Patterns to Avoid

- **Anemic domain model**: Entities with only getters/setters, logic in services
- **God aggregate**: Too many entities under one root (split by invariant
  boundary)
- **Repository per entity**: Only aggregate roots get repositories
- **Leaking persistence**: Domain objects should not know about storage
- **Phantom events**: dispatching domain events before the transaction commits
- **Silent handler failure**: settling all handlers without logging the
  rejected ones
- **Leaky events**: putting the aggregate or ORM object in an event payload
- **Domain objects as API responses**: serializing aggregates straight to
  JSON, so every internal change breaks the client project
- **Domain events as public contracts**: publishing domain events to other
  services without an explicit, versioned integration event

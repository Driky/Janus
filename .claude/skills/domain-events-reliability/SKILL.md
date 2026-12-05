---
name: "domain-events-reliability"
description: "Use when designing, implementing or reviewing domain events, event buses, or event handlers, to avoid lost, phantom, duplicate or silently failing events in production."
---

# Domain Events: Production Reliability Checklist

Language-agnostic. Apply when writing or reviewing code that emits or handles domain events. For each item, check the code; if the failure mode is present, apply the fix or flag it.

## 1. Emit only after commit
- Failure: events emitted mid-transaction announce facts a rollback later erases (phantom events).
- Fix: aggregates/services *record* events; the unit of work dispatches them only after a successful commit. A rollback must never reach dispatch.

## 2. Never lose failures silently
- Failure: dispatch that collects results but never inspects them swallows handler errors; the request succeeds and nobody notices.
- Fix: inspect every handler outcome. Log failures with event type, event ID and handler name; emit a metric; alert on it. Give handlers identifiable names.

## 3. Contain handler failures
- Concept: each handler is its own failure domain. Whatever "failure" means in the language (returned error, thrown exception, rejected promise, panic, crashed process), it must not escape the handler and take down sibling handlers, the operation that emitted the event, or the whole runtime.
- Failure: one broken integration (e.g. a chat notification) aborts the other handlers, fails a request that already committed, or kills the server.
- Fix: make the dispatcher own the boundary around every handler, not each handler author:
  - cover *every* failure channel the language has, not just the common one (e.g. both returned errors and panics; both sync throws and async rejections; abnormal exits of spawned processes);
  - run every handler regardless of the others' outcome;
  - turn each failure into an outcome value that feeds item 2;
  - decide explicitly, per event, whether a handler failure affects the caller (usually it should not).
- Use the language's native isolation idiom rather than inventing one: e.g. supervised/monitored processes where failures are isolated by design, per-goroutine recovery plus checked errors, or awaited and caught async calls. Beware concurrency primitives that cancel siblings on first error when you want independent handlers.

## 4. Survive process death
- Failure: in-memory events vanish if the process is killed between commit and dispatch (deploy, OOM, hard kill, serverless freeze after response). Fire-and-forget makes this window larger.
- Fix: when delivery matters, make it durable: write an outbox row (or enqueue a job in a DB-backed queue) **in the same transaction** as the data; a separate relay publishes it. Graceful shutdown draining helps but does not cover hard kills.

## 5. Assume at-least-once delivery
- Failure: retries and relay crashes (published but not marked sent) deliver the same event twice.
- Fix: every handler is idempotent. Each event carries a unique ID; handlers record/check processed IDs or use naturally idempotent writes. This is still required with an outbox.

## 6. Protect request latency
- Failure: synchronously awaited handlers make the request wait on every downstream call; one hung dependency stalls responses.
- Fix: timeouts on every outbound call in handlers; retries with backoff; circuit breakers. Prefer moving slow side effects to durable async delivery.

## 7. Immutable, minimal payloads
- Failure: passing live entities/ORM objects or shared mutable references lets handlers mutate state other code depends on.
- Fix: payloads contain IDs and plain immutable facts only. Handlers re-load what they need.

## 8. No ordering assumptions between handlers
- Failure: handlers complete in no guaranteed order; dependent steps break.
- Fix: steps that must run in sequence go in a single handler (or an explicit workflow), not separate handlers.

## 9. Know what in-process events do and don't give you
- They decouple code ownership and tests, not runtime fate: no independent retries, delivery guarantees, or scaling.
- When those matter, publish out of process (outbox, broker, durable queue).
- Events crossing service boundaries are *integration events* with versioned, explicit contracts; keep them distinct from internal domain events.

## Review output
When reviewing, report each violated item with: location, the concrete failure scenario, and the fix from this list.
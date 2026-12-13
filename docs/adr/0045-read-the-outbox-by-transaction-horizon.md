# 0045. Read the outbox in transaction ID order, up to the oldest open transaction, so appends take no lock

Date: 2026-12-05 · Status: Accepted

## Context

Ordering the outbox by a sequence alone would skip the rows of a transaction that took a lower number and committed later. The first outbox avoided that with one global advisory lock that every transaction recording domain events took from its append to its commit, so sequence numbers became visible in commit order (#15). The repository owner rejected it: one global serialization point does not hold at the scale planned, and it made every test that records domain events run one after another (#15).

## Decision

Each outbox row has the ID of the transaction that recorded it (`xid8`, from `pg_current_xact_id()`, 64 bits, so it never wraps) and a sequence number, both from Postgres (#15). Appends take no lock. The outbox is read in the order of the transaction IDs, then the sequence numbers, and only the rows of transactions that have ended: those whose transaction ID is below the oldest one still open on the cluster, the horizon of the reading statement's own snapshot (`pg_snapshot_xmin(pg_current_snapshot())`), read in the same statement as the rows so the two always agree (#15). The stream position is one opaque token `<transaction>-<sequence>`.

Rejected (#15):

- The global lock above.
- A relay that stamps a commit-order position after commit: it keeps numeric IDs, but needs one process per cluster and an extra write per domain event, and adds latency.
- Tracking gaps in the sequence with a timeout: it loses domain events when a transaction outlives the timeout.
- Commit timestamps: they are not a strict order.

## Consequences

- A reader never meets a row behind its position.
- The order across transactions is the order they took their IDs, not the order they committed, so a domain event can arrive before one that caused it; a consumer must not assume causal order across transactions (#15). [ADR 0056](0056-event-version.md) restores one Event's order.
- The horizon costs latency, never stream messages: any open write transaction anywhere on the cluster, an idle one or a prepared one, holds rows back; a stall longer than 30 seconds warns, and the server must read from the primary, since a replica's snapshot does not give the primary's horizon. While held back, the stream reads again after 50 milliseconds, doubling up to the poll interval (#15). `idle_in_transaction_session_timeout` is the Janus admin's mitigation for idle sessions.
- A bare sequence number from a bot not yet redeployed resumes in transaction 0, where the rows recorded before transaction IDs were stored keep their old order, so it never skips (#15).
- A restore into a new cluster brings transaction IDs it has not reached, so the server folds such an outbox into transaction 0 at start, which is what makes the restored outbox readable at all. The fold reorders the restored history against every position the old database handed out with a transaction ID above 0, so a bot holding such a position would skip the restored rows it had not read yet; the fold therefore also clears every checkpoint. The fold and the `400` for a foreign position are safety nets only: a point-in-time restore of the same cluster rewinds transaction IDs and cannot be detected (#15).

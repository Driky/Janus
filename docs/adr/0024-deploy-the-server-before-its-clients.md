# 0024. Deploy the server before its clients, except for a change that tightens what the server accepts

Date: 2026-12-03 · Status: Accepted

## Context

The server and its two clients deploy separately, so for a while an old client talks to a new server or the other way round. The first design ordered every deploy server first (commit c5f68d86). The first rollout of the API tokens showed the exception: a new server requiring a token would answer `401` to old clients, which send none, while the old server ignores the extra header, so that rollout went clients first (#36, commit eda96fdd).

## Decision

Server first, then bot and web app, so a new API is live before any client uses it. A change that tightens what the server accepts (a new required header or field) goes the other way: clients first, then the server. Since the release always deploys the server first ([ADR 0023](0023-ci-deploys-releases.md)), such a change ships in two pushes to `main`, the clients' change first (#45, `tools/deploy/README.md`). Rolling the server back past a change its clients depend on also goes clients first; `apps/server/README.md` lists each such rollback (the checkpoints, the parked stream messages, the participation counts, among others).

## Consequences

- The release job enforces the order: the server deploys alone and must run healthy, and a failure there stops the release, before the bot and the web app deploy side by side (#45, `tools/deploy/README.md`).
- Clients must tolerate what a newer server sends: unknown domain event types are skipped ([ADR 0039](0039-skip-unknown-domain-event-types.md)), and a client ignores a role it does not know, so a new role can ship server first.
- A new participation status in a closed enum is a contract change the bot must decode before the server sends it; until it is redeployed, a bot that does not know a status answers Details with "the server refused".
- A context adds a domain event's variant before, or in the same deploy as, the code that records it ([ADR 0039](0039-skip-unknown-domain-event-types.md)).
- A rollback past a contract change takes ordered manual steps, written per change in `apps/server/README.md`.

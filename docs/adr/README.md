
| # | Decision | Date |
| --- | --- | --- |
| 0001 | [Each event is a post in one locked forum channel per Discord server](0001-each-event-is-a-forum-post.md) | 2026-12-03 |
| 0002 | [The bot requests the Server Members permission, behind a switch](0002-request-the-server-members-intent.md) | 2026-12-03 |
| 0003 | [A Person is independent of Discord, and a PersonId is never a Discord ID](0003-person-independent-of-discord.md) | 2026-12-03 |
| 0004 | [The web app is a second client of the application layer, not a bounded context](0004-web-app-is-a-client-not-a-context.md) | 2026-12-03 |
| 0005 | [Build a modular monolith whose modules talk through domain events backed by an outbox](0005-modular-monolith-with-outbox-domain-events.md) | 2026-12-03 |
| 0006 | [The bot process holds no state of its own](0006-bot-holds-no-state.md) | 2026-12-03 |
| 0007 | [Custom IDs carry the action and the event ID, and an action once posted is never renamed](0007-button-custom-ids-and-never-rename.md) | 2026-12-03 |
| 0008 | [Batch status card edits per card under a shared request budget](0008-batch-status-card-edits-per-card.md) | 2026-12-03 |
| 0009 | [Elixir for the server and the bot, SvelteKit with TypeScript for the web app, Postgres for storage](0009-elixir-sveltekit-and-postgres.md) | 2026-12-03 |
| 0010 | [The server's OpenAPI spec is the single contract, and both clients are generated from it](0010-openapi-spec-is-the-single-contract.md) | 2026-12-03 |
| 0011 | [IDs are UUIDv7](0011-uuidv7-ids.md) | 2026-12-03 |
| 0012 | [One monorepo: separate Mix projects linked by path, pnpm workspaces driven by Vite+](0012-monorepo-of-mix-projects-and-pnpm-workspaces.md) | 2026-12-03 |
| 0013 | [Vite+ is the TypeScript toolchain](0013-vite-plus-as-the-typescript-toolchain.md) | 2026-12-03 |
| 0014 | [The `boundary` library enforces dependency direction in Elixir at compile time](0014-boundary-for-elixir-dependency-direction.md) | 2026-12-03 |
| 0015 | [`dependency-cruiser` enforces dependency direction in the web app](0015-dependency-cruiser-for-typescript-dependency-direction.md) | 2026-12-03 |
| 0016 | [lefthook is the only git hook manager](0016-lefthook-is-the-only-hook-manager.md) | 2026-12-03 |
| 0017 | [CI runs the same lefthook commands as the local hooks](0017-ci-runs-the-lefthook-commands.md) | 2026-12-03 |
| 0018 | [The bot is an independent process that reaches the server only over HTTP](0018-bot-is-an-independent-process.md) | 2026-12-03 |
| 0019 | [Tests run against Postgres in Docker, not Testcontainers](0019-postgres-in-docker-for-tests.md) | 2026-12-03 |
| 0020 | [Only the bot talks to Discord; the server never knows Discord exists](0020-only-the-bot-talks-to-discord.md) | 2026-12-03 |
| 0021 | [The server sends domain events to the bot as server-sent events fed by the outbox, typed in the OpenAPI spec](0021-server-sent-events-from-the-outbox.md) | 2026-12-03 |
| 0022 | [Deploy with self-hosted Coolify, one resource and one Docker image per service](0022-deploy-with-self-hosted-coolify.md) | 2026-12-03 |
| 0023 | [CI deploys releases; Coolify's auto deploy stays off](0023-ci-deploys-releases.md) | 2026-12-03 |
| 0024 | [Deploy the server before its clients, except for a change that tightens what the server accepts](0024-deploy-the-server-before-its-clients.md) | 2026-12-03 |
| 0025 | [Back up database dumps to Google Drive with rclone, not Proton Drive](0025-back-up-to-google-drive-with-rclone.md) | 2026-12-03 |
| 0026 | [Preview deployments only for pull requests labelled `preview`](0026-preview-deployments-by-label.md) | 2026-12-03 |
| 0027 | [Coolify's auto-update is off](0027-coolify-auto-update-off.md) | 2026-12-03 |
| 0028 | [Pin the Postgres image by tag and digest](0028-pin-the-postgres-image-by-digest.md) | 2026-12-04 |
| 0029 | [Database names carry the checkout's folder name and a hash of its path](0029-per-checkout-databases.md) | 2026-12-04 |
| 0030 | [Keep TypeScript 6 as `typescript` and install TypeScript 7 beside it](0030-typescript-6-and-7-side-by-side.md) | 2026-12-04 |
| 0031 | [The server listens on IPv4 only, never publishes its port, and treats a request without `X-Forwarded-Proto` as internal](0031-server-binds-ipv4-and-publishes-no-port.md) | 2026-12-04 |
| 0032 | [The server's image migrates in its start command, not in Coolify's pre-deploy command](0032-migrate-in-the-new-container.md) | 2026-12-05 |
| 0033 | [Clients reach the server through the network alias `janus-server`](0033-server-network-alias.md) | 2026-12-05 |
| 0034 | [Each client of the server has its own API token](0034-one-api-token-per-client.md) | 2026-12-05 |
| 0035 | [The bot's health check is a heartbeat file checked by a command](0035-bot-health-check-by-heartbeat-file.md) | 2026-12-05 |
| 0036 | [The bot makes a member follow a post by editing a mention onto the status card, never with the add-member call](0036-follow-a-post-by-mention-edit.md) | 2026-12-05 |
| 0037 | [PersonIds and EventIds are made in Elixir, never asked of Postgres](0037-generate-ids-in-elixir.md) | 2026-12-05 |
| 0038 | [Domain events travel in a `DomainEvent` envelope that carries IDs and plain facts only](0038-domainevent-envelope.md) | 2026-12-05 |
| 0039 | [Clients skip domain event types and roles they do not know](0039-skip-unknown-domain-event-types.md) | 2026-12-05 |
| 0040 | [The Elixir client adds a generation step that makes every component schema reachable](0040-generate-every-schema-in-the-elixir-client.md) | 2026-12-05 |
| 0041 | [Discord server admin is read from each interaction's permissions and never stored](0041-discord-server-admin-read-per-interaction.md) | 2026-12-05 |
| 0042 | [The bot asks for the forum permissions it gives itself, plus Manage Channels and Manage Roles](0042-bot-install-permissions.md) | 2026-12-05 |
| 0043 | [A handler failure is logged and moved past, not retried by the stream](0043-move-past-handler-failures.md) | 2026-12-05 |
| 0044 | [Every interaction is acknowledged first, then resolves the acting Person, then works, through one runner](0044-acknowledge-resolve-then-work.md) | 2026-12-05 |
| 0045 | [Read the outbox in transaction ID order, up to the oldest open transaction, so appends take no lock](0045-read-the-outbox-by-transaction-horizon.md) | 2026-12-05 |
| 0046 | [The event endpoints name the acting Person by PersonId](0046-acting-person-by-person-id.md) | 2026-12-06 |
| 0047 | [The server keeps each consumer's stream checkpoint, and retention keeps what a checkpoint has not read](0047-server-keeps-consumer-checkpoints.md) | 2026-12-06 |
| 0048 | [Store an event's start as a UTC instant with its IANA zone, converted once from the wall clock](0048-store-instants-in-utc-with-their-zone.md) | 2026-12-06 |
| 0049 | [The time zone database is the `tz` library, compiled in](0049-compile-in-the-time-zone-database.md) | 2026-12-06 |
| 0050 | [A stream message the bot's stream crashes on three times in a row is parked](0050-park-a-stream-message-after-three-crashes.md) | 2026-12-06 |
| 0051 | [The bot finds an unrecorded event post in Discord by its title and marker, and sweeps duplicates](0051-find-event-posts-by-marker-and-sweep-duplicates.md) | 2026-12-06 |
| 0052 | [A Discord server admin has no organizer right of its own](0052-discord-server-admin-has-no-organizer-right.md) | 2026-12-07 |
| 0053 | [Participation statuses in the reads are a closed enum, so a new status is a contract change](0053-participation-statuses-are-a-closed-enum.md) | 2026-12-10 |
| 0054 | [A critical handler's failure freezes its Event, which the server retries](0054-critical-handlers-freeze-their-event.md) | 2026-12-11 |
| 0055 | [An autocomplete is answered with its choices only and resolves no Person](0055-autocomplete-resolves-no-person.md) | 2026-12-11 |
| 0056 | [Each Event carries a version that numbers its domain events in the order it changed](0056-event-version.md) | 2026-12-11 |
| 0057 | [A withdrawal is told to the organizers by a mention in the event post, not by a direct message](0057-withdrawal-notice-mentions-organizers-in-the-post.md) | 2026-12-11 |
| 0058 | [One-time effects are claimed and completed on the server](0058-one-time-effects-claimed-on-the-server.md) | 2026-12-11 |
| 0059 | [A reschedule turns every participant Going back to Interested](0059-reschedule-turns-going-back-to-interested.md) | 2026-12-12 |
| 0060 | [Two reschedules at once both store, the last to commit winning](0060-reschedule-last-write-wins.md) | 2026-12-12 |
| 0061 | [Going and Can't make it carry the version of the date they were drawn for](0061-going-and-cant-make-it-carry-the-date-version.md) | 2026-12-12 |
| 0062 | [The archiving delay runs from the marking as took place, not from the event's end](0062-archiving-delay-runs-from-the-marking.md) | 2026-12-12 |
| 0063 | [The server runs no outbox consumer: what it must do after a domain event, it drives from stored state](0063-server-drives-effects-from-stored-state.md) | 2026-12-12 |
| 0064 | [A date poll closes once, and its event keeps Picking a date until a date is set](0064-a-date-poll-closes-once.md) | 2026-12-14 |
| 0065 | [The tally counts the roster's ballots, ranks by who is available, and ballots are public](0065-the-tally-counts-the-roster-available-first.md) | 2026-12-14 |
| 0066 | [The organizers learn a poll closed by a direct message, sent without opt-in](0066-poll-closed-notice-by-direct-message.md) | 2026-12-14 |
| 0067 | [The bot depends on a fork of Nostrum's master that keeps a form's Label and its values](0067-nostrum-from-a-fork-on-master.md) | 2026-12-14 |

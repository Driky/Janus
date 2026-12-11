# Event planner: story slicing

Dec 3, 2026 · @Driky

## How to read this

The project is cut into 135 thin stories under 13 epics, ordered in waves. Stories in the same wave with no dependency between them can run in parallel. Source of truth: [Event planner: Discord bot and web app design](design.md).

**One story = one observable behaviour**, cut vertically through every layer it needs (domain, API, bot or web), with its tests, mergeable on its own. When a feature's contract unlocks two clients, the contract is its own story (`C` stories).

**Grouping.** Each epic becomes a GitHub milestone *and* an issue labelled `epic` that lists its stories as a task list. Platform work is its own epic (E0) for the setup that everything waits on; later ops work (backups, previews, restore test) stays in E0 but is scheduled in later waves, so it never blocks feature work.

**Story IDs** (`S-001`…) are for this doc only; the filing agent maps them to issue numbers and rewrites `Blocked by` with real `#` links.

### Issue template

- **Title**: imperative, ≤ 70 characters
- **Story**: As a … I want … so that …
- **Acceptance criteria**: Given / When / Then
- **Blocked by**: story IDs
- **Labels**: `epic:<E#>`, `ctx:<context>`, `type:<feature|infra|spike|contract|decision|chore>`, `wave:<n>`
- **Design ref**: section name in the design doc

### Context labels

| Label | Bounded context |
| --- | --- |
| `ctx:planning` | Event Planning |
| `ctx:prep` | Preparation |
| `ctx:ledger` | Expenses and Settlement |
| `ctx:inbox` | Action Inbox and Notifications |
| `ctx:discord` | Discord Integration (bot) |
| `ctx:identity` | Identity and Access |
| `ctx:web` | Web app |
| `ctx:platform` | Repo, CI, deploy, ops |

### Defaults adopted from the open questions

| # | Decision written into acceptance criteria |
| --- | --- |
| 1 | Merging persons in the same event keeps the Discord identity's RSVP and votes, sums expense shares, audits the merge |
| 2 | Plus-ones are split by head; adjustable per expense |
| 3 | A removed person's share is spread evenly over the remaining beneficiaries of that expense |
| 4 | The organizers resolve disputed transfers as moderation, audited |
| 5 | One currency per event |
| 6 | Invite links expire at the event date; web-only Persons see display names only |
| 7 | Private events are not supported in v1 |
| 8 | Web shows the browser's zone; emails state the event's zone |
| 9 | Personal-data policy is a decision story (S-132) that blocks launch |

## Waves

The critical path is 21 waves long and runs through the walking skeleton, the domain event stream, publishing an event, expenses, then settlement. A story's wave is one more than the highest wave among its blockers, so every story in a wave can start as soon as the previous waves land. Waves 1 to 8 are platform setup, the `/ping` slice and the spikes; Coolify (S-002) starts on day one in parallel with the repo skeleton.

| Wave | Stories that can start in parallel |
| --- | --- |
| 1 | S-001, S-002, S-132 |
| 2 | S-003, S-004, S-006, S-007 |
| 3 | S-005, S-022, S-129 |
| 4 | S-008, S-009, S-013, S-020, S-032, S-130 |
| 5 | S-010, S-018, S-019, S-021, S-025, S-112 |
| 6 | S-011, S-012, S-023, S-024, S-033, S-041, S-061, S-080, S-090, S-091, S-100 |
| 7 | S-014, S-015, S-017, S-026, S-027, S-028, S-029, S-030, S-031, S-034, S-039 |
| 8 | S-016, S-035, S-036 |
| 9 | S-037, S-040, S-069, S-108, S-131 |
| 10 | S-038, S-070, S-073, S-086, S-115, S-128 |
| 11 | S-042, S-071, S-077, S-078, S-125 |
| 12 | S-043, S-044, S-126 |
| 13 | S-045, S-049, S-050, S-055, S-058, S-059, S-109, S-111, S-122, S-127 |
| 14 | S-046, S-047, S-048, S-051, S-052, S-053, S-054, S-060, S-062, S-081, S-087, S-113, S-135 |
| 15 | S-056, S-063, S-066, S-074, S-082, S-083, S-088, S-092, S-114, S-116 |
| 16 | S-057, S-064, S-065, S-068, S-072, S-075, S-076, S-084, S-085, S-089, S-093, S-094, S-098, S-099, S-107, S-110, S-117, S-120, S-121, S-133 |
| 17 | S-067, S-079, S-095, S-096, S-097, S-101, S-118 |
| 18 | S-102, S-119, S-123 |
| 19 | S-103, S-104, S-124 |
| 20 | S-105, S-134 |
| 21 | S-106 |

Waves are a ceiling on parallelism, not a schedule: with a small team, pick from the lowest open wave, and prefer stories on the critical path (S-011 → S-035 → S-043 → S-092 → S-101).

## Stories by epic

Each table is sorted by wave, so reading top to bottom is chronological within the epic.

### E0 Platform setup and quality gates

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-001 | Create the monorepo skeleton | Repo has apps/server, apps/bot, apps/web, api/ and a README with setup steps | None | 1 |
| S-002 | Install Coolify on our server | Coolify dashboard reachable over HTTPS; admin login works | None | 1 |
| S-003 | Provision Postgres 19 in Coolify | postgres:19 resource on the internal network only; connection URL stored as a secret | S-002 | 2 |
| S-004 | Run Postgres 19 locally with Docker Compose | docker compose up -d db starts postgres:19 matching production | S-001 | 2 |
| S-006 | Scaffold the bot with Nostrum | Bot connects to a test guild and logs ready | S-001 | 2 |
| S-007 | Scaffold the SvelteKit web app with Vite+ | vp dev serves a home page; vp test runs one Vitest test | S-001 | 2 |
| S-005 | Scaffold the Phoenix server with /health | GET /health returns 200; one ExUnit test against local Postgres passes | S-001, S-004 | 3 |
| S-022 | Add fallow and dependency-cruiser to the web app | Dead code and forbidden imports (domain, api, routes rules) fail CI | S-007 | 3 |
| S-008 | Add a CI workflow that builds and tests each app | On PR, each app builds and runs its unit tests; Postgres runs as a service container | S-005, S-006, S-007 | 4 |
| S-020 | Enforce dependency direction with boundary | A wrong-way call between Domain/Application/Infrastructure fails compilation | S-005 | 4 |
| S-018 | Enforce Elixir format, Credo strict and warnings-as-errors | CI fails on unformatted code, Credo issues or compile warnings | S-008 | 5 |
| S-019 | Run Dialyxir with cached PLTs | CI runs Dialyzer on server and bot; PLTs cached between runs | S-008 | 5 |
| S-021 | Run vp check and svelte-check --tsgo in CI | Format, lint and type errors in apps/web fail CI | S-008 | 5 |
| S-025 | Wire property-based testing | StreamData and fast-check each run one sample property in CI | S-008 | 5 |
| S-023 | Fail CI on contract drift | CI regenerates spec and clients and fails if git diff is not empty | S-008, S-010 | 6 |
| S-024 | Set up lefthook pre-commit and pre-push | pre-commit formats staged files; pre-push runs the full gate; CI calls the same commands | S-018, S-021 | 6 |
| S-026 | Add a Playwright smoke test | Playwright loads the home page; runs on pre-push only when apps/web changed | S-012 | 7 |

### E1 Walking skeleton

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-009 | Define /ping in the OpenAPI spec | open\_api\_spex writes api/openapi.json with a typed /ping response | S-005 | 4 |
| S-013 | Deploy the server to Coolify | Server image builds from a multi-stage Dockerfile; migrations run pre-deploy; /health is the health check | S-003, S-005 | 4 |
| S-010 | Generate both clients with mix api.gen | One command regenerates the spec, the Elixir client and the TypeScript types | S-009 | 5 |
| S-011 | Answer /ping in Discord through the server | /ping in Discord replies privately with the server's response via the generated client | S-006, S-010 | 6 |
| S-012 | Show server status on the web home page | Home page shows the /ping result via openapi-fetch | S-007, S-010 | 6 |
| S-014 | Deploy the bot to Coolify | Bot image runs with server URL, API token and Discord token from Coolify env; /ping works in prod | S-002, S-011 | 7 |
| S-015 | Deploy the web app to Coolify | adapter-node image served over HTTPS; home page shows prod ping | S-002, S-012 | 7 |
| S-017 | Authenticate the bot to the server with an API token | Requests without a valid token get 401; bot sends its token | S-011 | 7 |
| S-016 | Deploy on merge to main | A green push to main deploys only changed services, server before clients | S-008, S-013, S-014, S-015 | 8 |

### E2 Spikes

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-027 | Spike: system line when the bot makes someone follow a post | Written finding: is a visible line posted, and how to avoid it | S-011 | 7 |
| S-028 | Spike: Server Members permission review threshold | Written finding: server count that triggers Discord review | S-011 | 7 |
| S-029 | Spike: lock the forum to bot-created posts | Written finding: permissions that let only the bot post and tag while members reply | S-011 | 7 |
| S-030 | Spike: dropdowns and user pickers in pop-up forms | Written finding: can the expense form's 'shared by' be a user picker | S-011 | 7 |
| S-031 | Spike: rate limits on frequent status-card edits | Written finding: safe edit rate and batching window | S-011 | 7 |

### E3 Foundation: events pipe, identity, server setup

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-032 | Publish domain events through an outbox table | A domain event and its outbox row commit in one transaction | S-005 | 4 |
| S-033 | Define the event envelope in the OpenAPI spec | oneOf envelope keyed by type; both generators emit typed structs | S-010 | 6 |
| S-034 | Stream the outbox's domain events over SSE | SSE endpoint emits outbox rows with sequence numbers in the SSE `id` field | S-032, S-033 | 7 |
| S-039 | Route buttons by action and event ID | Button IDs carry action and event ID; a click on an old message works after restart | S-011 | 7 |
| S-035 | Consume the domain event stream in the bot | Bot reconnects with Last-Event-ID; a stream message received again is handled once (idempotent) | S-034, S-017 | 8 |
| S-036 | Create a Person on first Discord interaction | First interaction creates a Person with a UUIDv7 PersonId and a linked Discord identity | S-017 | 8 |
| S-037 | Configure the Discord server's forum channel | A Discord server admin runs a setup command, picks the forum channel; settings saved per Discord server | S-036, S-029 | 9 |
| S-040 | Recognise Discord server admins | A person with Discord admin rights is treated as Discord server admin in role checks | S-036 | 9 |
| S-038 | Post the pinned Start here post | After setup, the bot posts and pins Start here with New event and My to-do list buttons | S-037 | 10 |

### E4 Events and attendance

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-041 | Define event creation and publish endpoints | Spec has draft, publish and get-event endpoints; clients regenerated | S-010 | 6 |
| S-042 | Draft an event from the New event button | Button opens a form (title, description, fixed date); EventDrafted; private setup card shown | S-038, S-039, S-041 | 11 |
| S-043 | Publish an event as a forum post | Publish creates the post with a status card and the Scheduled tag | S-042, S-035 | 12 |
| S-044 | Open the creation form with /event new | /event new opens the same form as the button | S-042 | 12 |
| S-045 | Declare interest with the Interested button | Click adds me to the roster; status card count updates | S-043 | 13 |
| S-049 | Batch status-card edits | Edits within a few seconds collapse into one Discord edit | S-043, S-031 | 13 |
| S-050 | Open my private event view with Details | Details shows the Overview tab: date, place, who is going, my status | S-043 | 13 |
| S-055 | Start an event as a call for interest | Mode 'call for interest' publishes without a date under Gauging interest | S-043 | 13 |
| S-058 | Cancel an event | Cancelled tag; post closed and locked | S-043 | 13 |
| S-059 | Mark events as taken place after their date | Scheduler emits EventTookPlace when the date passes | S-043 | 13 |
| S-046 | Follow the post when interested | Interested makes the person follow the post | S-045, S-027 | 14 |
| S-047 | Confirm attendance with Going | Going is offered only when scheduled; headcount updates | S-045 | 14 |
| S-048 | Decline with Can't make it | Can't make it sets Declined; I can come back later with Interested | S-045 | 14 |
| S-051 | Refresh private cards and validate clicks | Refresh redraws the card; a stale click is checked against current state | S-050 | 14 |
| S-052 | Withdraw from an event | Withdraw from the Overview tab sets Withdrawn and notifies the organizer | S-050 | 14 |
| S-053 | Open an event with /event view | /event view autocompletes the name and opens my private view | S-050 | 14 |
| S-054 | List events with /events | /events lists server events with my status and a dropdown to open one | S-050 | 14 |
| S-060 | Archive events with no money | After it took place with no expenses: Done tag, post closed and locked | S-059 | 14 |
| S-135 | Set the place of an event | Organizer sets or clears the place from the setup card; PlaceSet; status card and Overview show it | S-050 | 14 |
| S-056 | Set a date on a call-for-interest event | Organizer sets a date; EventScheduled; interested people asked to confirm | S-055, S-047 | 15 |
| S-057 | Reschedule an event | New date; confirmations requested again | S-056 | 16 |

### E5 Date poll

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-061 | Define date poll endpoints | Spec has open poll, vote, close and pick endpoints | S-010 | 6 |
| S-062 | Open a date poll | Organizer adds options and a deadline; Picking a date tag | S-061, S-055 | 14 |
| S-063 | Vote on dates with a dropdown | Multi-select yes/no; tally shows on the status card | S-062 | 15 |
| S-066 | Close the poll at its deadline | Scheduler closes the poll; no votes accepted after | S-062 | 15 |
| S-064 | Change my vote | Re-selecting updates my ballot and the tally | S-063 | 16 |
| S-065 | Pick the date as organizer | DatePollClosed, DateChosen, EventScheduled; confirmations requested | S-063 | 16 |
| S-068 | Bump a poll about to close | One reminder per event in the post before the deadline | S-066 | 16 |
| S-067 | Auto-accept a clear leader | With auto-accept on, a clear leader is chosen; a tie goes to the organizer | S-066, S-065 | 17 |

### E6 Action list and notifications

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-069 | Build the action list read model | Domain events add and clear per-person pending actions | S-035 | 9 |
| S-070 | Show my actions with /me | /me lists pending actions across events, each with its button | S-069 | 10 |
| S-073 | Mention people with pending actions | Post mention names people, not the action, with a button to their list | S-069 | 10 |
| S-071 | Open my actions from the pinned post | My to-do list button shows the same list as /me | S-070, S-038 | 11 |
| S-077 | Post a daily digest | At most one per day per event, only when something changed or a deadline is near | S-073 | 11 |
| S-078 | Opt in to direct messages | Preference toggle; money hand-offs also DM opted-in people | S-073 | 11 |
| S-074 | Set a commitment deadline | Organizer sets a deadline after the date is fixed | S-047 | 15 |
| S-072 | List pending votes as actions | Open polls I have not voted on appear in /me | S-069, S-063 | 16 |
| S-075 | Remind interested-only people before the deadline | Interested-only people are mentioned before it passes | S-074, S-073 | 16 |
| S-076 | Apply the commitment deadline | Interested-only people stay listed but leave headcount and splits; organizer flagged | S-074 | 16 |
| S-079 | Show the Organizer tab | Organizers see interested-not-confirmed people and pending items | S-050, S-076 | 17 |

### E7 Preparation

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-080 | Define task and info-request endpoints | Spec has task add/claim/assign/done and question/answer endpoints | S-010 | 6 |
| S-086 | Ask participants a question | Organizer question lands in every participant's actions | S-080, S-069 | 10 |
| S-081 | Add a task | Add task form (item, booking, chore); shown in Tasks tab and on the status card | S-080, S-050 | 14 |
| S-087 | Answer a question | Answer clears the action; editable until the event took place | S-086, S-059 | 14 |
| S-082 | Claim a task | Claim dropdown assigns me; task appears in my actions | S-081, S-069 | 15 |
| S-083 | Assign a task as organizer | Assignee is notified | S-081, S-073 | 15 |
| S-088 | Flag unclaimed tasks near their due date | Included in the digest and the Organizer tab | S-081, S-077 | 15 |
| S-084 | Mark a task done | Done form with optional cost; task closes | S-082 | 16 |
| S-085 | Release tasks on withdrawal | Withdrawing or declining reopens my claimed tasks | S-082, S-052 | 16 |
| S-089 | Page long dropdowns | Over 25 options are paged and link to the web view | S-082 | 16 |

### E8 Expenses

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-090 | Define ledger endpoints | Spec has expense add/amend/void and balance endpoints | S-010 | 6 |
| S-091 | Model money and the ledger | Money value type; property test: balances always sum to zero | S-025 | 6 |
| S-092 | Add an expense split equally | Add expense form; split equally among Going; one currency per event | S-090, S-091, S-047, S-030 | 15 |
| S-093 | See my balance privately | Money tab shows my balance, who I owe and who owes me; nothing in the post | S-092 | 16 |
| S-094 | Edit my expense as an amendment | Edit records who, when, before and after; balances recomputed | S-092 | 16 |
| S-098 | Keep shares of people who withdraw | Withdrawn people keep owing their shares | S-092, S-052 | 16 |
| S-099 | Prompt for remaining expenses after the event | EventTookPlace prompts expense entry and suggests settling | S-059, S-092 | 16 |
| S-095 | Void an expense | Void is audited; balances recomputed | S-094 | 17 |
| S-096 | Edit any expense as organizer | The organizers, the bot admin and the Janus admin can amend or void any expense, audited | S-094, S-128 | 17 |
| S-097 | Record an expense from a done task | Done with a cost prompts a prefilled expense | S-084, S-092 | 17 |

### E9 Settlement

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-100 | Define settlement endpoints | Spec has settle-up, mark-sent, confirm, dispute, resolve | S-010 | 6 |
| S-107 | Keep the ledger open on cancel | Cancelling an event with expenses keeps settlement available | S-058, S-092 | 16 |
| S-101 | Settle up | Organizer proposes transfers; each debtor told privately what and to whom; Settling up tag | S-100, S-093 | 17 |
| S-102 | Mark a transfer as paid | I've paid sets Sent and mentions the creditor | S-101, S-073 | 18 |
| S-103 | Close the event when settled | All transfers closed: EventSettled, then archived Done | S-102, S-060 | 19 |
| S-104 | Require payment confirmation | Event setting makes Sent wait for the creditor | S-102 | 19 |
| S-105 | Confirm or dispute a transfer | Only the creditor confirms or disputes | S-104 | 20 |
| S-106 | Resolve a dispute as organizer | The organizers resolve it, closing it as moderation if needed, audited; the bot admin and the Janus admin may close it as moderation too | S-105 | 21 |

### E10 Web app and web-only Persons

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-112 | Send transactional email | Mail provider wired; key in Coolify env | S-013 | 5 |
| S-108 | Sign in to the web app with Discord | Discord OAuth maps to the same Person as the bot | S-036, S-015 | 9 |
| S-115 | Email web-only participants | Same notifications as Discord by email, event time zone stated | S-112, S-069 | 10 |
| S-109 | View an event on the web | Event page shows date, roster and my status | S-108, S-043 | 13 |
| S-111 | Create an invite link | Organizer creates a revocable link expiring at the event date | S-043 | 13 |
| S-113 | Join as a web-only Person by email link | Invite link + emailed sign-in link creates a web-only Person, Interested | S-111, S-112, S-109 | 14 |
| S-114 | Register a passkey | Signed-in user can add a passkey and sign in with it | S-113 | 15 |
| S-116 | Link Discord to a web-only account | Persons merge: Discord RSVP and votes kept, shares summed, merge audited | S-113, S-108 | 15 |
| S-110 | Fill the availability grid | Yes / if needed / no per option; tally matches Discord | S-109, S-063 | 16 |
| S-117 | Split expenses unevenly on the web | By shares or exact amounts; shares sum to the amount | S-109, S-092 | 16 |
| S-120 | Use the task board on the web | Full task list with claim and done | S-109, S-082 | 16 |
| S-118 | View the audit log on the web | Ordered expense and roster changes, visible to participants | S-109, S-094 | 17 |
| S-119 | View the settlement overview on the web | Transfers and their status for the event | S-109, S-101 | 18 |

### E11 Refinements

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-128 | Let the bot admin moderate | The bot admin and the Janus admin can take every moderation action on any event; every action audited | S-040 | 10 |
| S-125 | Detect people leaving the post | PostLeft DMs withdraw-or-stay; blocked DMs flagged on /me and to the organizer | S-035, S-028, S-070 | 11 |
| S-126 | Switch off member tracking per server | Server setting disables the Server Members feature | S-125 | 12 |
| S-122 | Name co-organizers | Co-organizers get organizer rights | S-043 | 13 |
| S-127 | Post a chat-channel notice on publish | Optional one-line notice with link in the Discord server admin's chosen channel | S-043, S-037 | 13 |
| S-121 | Add plus-ones | Headcount includes plus-ones; shares split by head fall on the host | S-047, S-092 | 16 |
| S-123 | Remove participants | Organizer removes one person or everyone not going | S-079 | 18 |
| S-124 | Reassign a removed person's shares | Spread evenly over that expense's remaining beneficiaries; audited | S-123, S-092 | 19 |

### E12 Ops and launch readiness

| ID | Story | Acceptance | Blocked by | Wave |
| --- | --- | --- | --- | --- |
| S-132 | Decide the personal-data policy | Written policy: stored emails, retention after an event, account deletion | None | 1 |
| S-129 | Back up the database to Google Drive | Scheduled Coolify dumps synced by rclone to a Drive folder | S-003 | 3 |
| S-130 | Test restores weekly | Agent restores the newest dump into postgres:19, runs migrations and smoke queries; alerts on failure or dump older than 26 h | S-129 | 4 |
| S-131 | Deploy previews for labelled PRs | preview label triggers Coolify PR deploy; removed on merge or close | S-016 | 9 |
| S-133 | Delete my account | Deletion and retention follow the policy | S-132, S-116 | 16 |
| S-134 | Launch to the first server | Prod Discord app configured, bot invited, forum set up, smoke run done | S-016, S-103, S-113, S-133 | 20 |

## Instructions for the filing agent

The epic tables above are the machine-readable source: one row per story, same five columns everywhere. [`stories.json`](stories.json) holds the same data plus labels.

1. Create the labels: `epic`, `epic:E0`…`epic:E12`, the eight `ctx:` labels, `type:feature|infra|spike|contract|decision|chore`, `wave:1`…`wave:21`.
2. Create one milestone per epic, titled `E<n> <epic name>`.
3. File stories in wave order (lowest first), so every `Blocked by` target already has an issue number. Keep a map from `S-xxx` to `#n`.
4. Type label: titles starting with `Spike:` → `spike`; `Define … endpoints` or `… in the OpenAPI spec` → `contract`; `Decide …` → `decision`; E0, E1 deploy stories and E12 ops stories → `infra`; scaffolding → `chore`; everything else → `feature`. The JSON already carries these.
5. Body: the story line (write it from the title and the actor implied by the acceptance), the acceptance expanded into Given/When/Then, `Blocked by: #a, #b`, and the design-doc section it comes from.
6. File one `epic`-labelled issue per epic with a task list of its story issues, then add the story issues as sub-issues if the repo has them enabled.
7. Do not invent stories. Anything the design doc mentions that seems missing goes into one issue titled `Slicing gaps` for a human to review.

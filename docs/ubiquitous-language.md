# Event planner: ubiquitous language

The words the project uses for its domain, one meaning each. Source of truth for the rules behind them: [Event planner: Discord bot and web app design](design.md).

## How to use this file

- Use these words, in these meanings, in code, docs, commit messages and conversation. When a word here has a code name, the code uses that name.
- This file holds vocabulary only. For rules, architecture and decisions, follow the link on each term to the design section.
- Read [Words to keep apart](#words-to-keep-apart) first: it lists the words that are easy to mix up and the wording to use instead.
- Sections go by area, terms alphabetically within a section. A term in **bold** inside a definition is defined in this file.
- Where the design is silent or unclear, the term says so, and [Open](#open) lists the question. Do not settle an open point by picking a meaning: ask.

## Words to keep apart

| Word | Meanings to tell apart | Wording to use |
| --- | --- | --- |
| event | The gathering being planned; a recorded fact; one item on the bot's stream | "event" alone means the gathering (**Event**) and nothing else. A recorded fact is a **domain event**, always written in full. One domain event as it travels on the stream is a **stream message**. Also keep apart: the `Event` API schema (the gathering) and the `DomainEvent` schema (the envelope), an SSE "event" (say stream message), a telemetry event (say telemetry event), and the "event stream" (say domain event stream, or the stream). |
| event ID | An Event's ID; a domain event's UUID; the SSE event ID | **EventId** (`event_id` in the API and in a **button ID**) is the Event's. The domain event's UUID is its **envelope ID** (the envelope's `id`; `event_id` in `Server.DomainEvents.Published` and `StoredEvent`). The SSE event ID is a **position**. Say "envelope ID" and "position" for the last two. |
| server | A Discord server (a guild); the Janus server application; the machine it runs on | A Discord server is always "Discord server", never bare "server", and "guild" only when quoting Discord's API or Nostrum. "The server" is the Janus server application (`apps/server`, release `server`). The machine is the host. **Server settings** and the **Discord server admin** are about a Discord server; Discord's own "Server Settings" menu is Discord's UI. In code, the `server` request field is the **Discord server context**, and the bot's `Bot.Discord.Application.Server` is its port to the server application. |
| post, message | A forum post; a Discord message; a stream message; a direct message | A **forum post** is a thread in the forum channel; it holds **messages**. Its first message is the status card (or the Start here message). "Message" alone means a Discord message in a channel or post. A direct message is always "direct message". A **stream message** is never a Discord message. A **private reply** is not a message in the post. |
| command | A slash command; a domain command | A Discord command is a **slash command** (`/event new`). What the bot asks of the server is a **domain command**, or command when the context is the server. |
| phase, status, tag | A timeline phase; an Event lifecycle status; a forum tag | **Phases** group the timeline (Kick-off, Date, Attendance, Preparation, Money, Closure). **Event lifecycle statuses** are the Event's state. **Tags** show most statuses on the post but are not the status. |
| Done | An Event lifecycle status (and its tag); a Task status | Say "the event is Done" or "the task is Done"; never Done alone where both could apply. |
| admin | Discord server admin; bot admin; Janus admin | Always one of the three, never "admin" alone, and never "server admin" or "operator". The **Discord server admin** configures one Discord server, and is an organizer only of the Events they drafted or were named co-organizer of; the **bot admin** is the moderation role on any Event; the **Janus admin** operates the Janus installation and is the highest authority in Janus, able to take every moderation action on any Event. One human may hold several, and the roles stay apart. **Admin rights** is the Discord fact behind the first. |
| member, user, Person, participant | A Discord member; a web-only Person; the domain's person; a Person's part in one Event | **Person** is the domain's actor, independent of Discord. **Discord member** is the Discord side of a Person in a Discord server. A **web-only Person** is a Person with no Discord identity; say that, never "web-only user" or "web-only guest". A **participant** is a Person with a **Participation** in one Event, whatever its status; the **roster** is the participants who are Interested or Going, the **attendees** those Going. |
| guest | A web-only Person; a plus-one; someone who opened an invite link | There is no guest kind: say **web-only Person** for a Person with no Discord identity and **plus-one** for someone who comes with a participant. Someone who opens an invite link and does not sign in is not stored. |
| identity | A linked identity of a Person; the Identity and Access context | "Identity" alone is a **linked identity** (Discord account, email, passkey). The context is always "Identity and Access". |
| setup | The setup card of an event; the forum setup | The **setup card** is the private card after drafting an event. Forum setup is `/setup` (code `ForumSetup`). |
| closed, archived | A closed Discord thread; a closed transfer; the archived Event | A forum post is "closed" (Discord's API calls it archived, `ForumPost.archived?`). A transfer is **closed** when Confirmed or Waived, or Sent when the Event does not require payment confirmation: say "closed transfer" where a closed forum post could be meant. `EventArchived` is the domain event that makes the Event Done. |
| time zone | The zone an Event's start is stated in; the zone a Person lives in; the zone a viewer's Discord shows times in | An Event's is its **event time zone**, part of its schedule. A Person's is the **Person's time zone**, a preference that prefills their next form. The viewer's zone is never known to the bot: Discord timestamp markup shows a time in it. |

## Shared kernel

The value types every context shares. [Design: Domain model](design.md#domain-model)

- **EventId:** the internal ID of an **Event**, a UUIDv7. In the API: `event_id` (the `Event` schema, `/api/events/{event_id}`). Not the envelope ID of a domain event.
- **Money:** an amount and its currency. No code yet. One currency per event is the suggested default of an open question ([Hotspots and open questions](design.md#hotspots-and-open-questions)).
- **PersonId:** the internal ID of a **Person**, a UUIDv7, never a Discord ID. Code: `Server.Identity.Domain.PersonId`; in the API `acting_person_id` and `organizer_ids`.

## Event Planning

[Design: Aggregates](design.md#aggregates), [Event timeline](design.md#event-timeline), [Event lifecycle](design.md#event-lifecycle)

- **Accepting new attendees:** an Event setting the organizers set: on by default, and they can turn it off, and on again. An Event accepts new attendees while it is on and its **headcount** is below its **maximum headcount**, if it has one. A participant who withdrew comes back on their own only while the Event accepts new attendees. Once it does not, a Person who is not a participant, or one who declined, may still click Interested, but cannot become Going until it accepts new attendees again.
- **Accepting new plus-ones:** an Event setting: whether plus-ones can be added. It follows **accepting new attendees** until the organizers open or close it themselves, so by default no plus-one can be added while the Event does not accept new attendees, its **maximum headcount** reached included; from then on it is independent of accepting new attendees. Adding a plus-one is refused while the Event does not accept new plus-ones, and in any case past the maximum headcount; plus-ones already held are not affected, and their host confirms Going with them, within the maximum headcount.
- **Attendee:** a participant who is Going: counted in **headcount** and in cost splits. The **roster** also holds the participants who are only Interested.
- **Auto-accept:** a setting by which, at the poll deadline, a date poll's clear leading option becomes the chosen date. A tie is never auto-accepted and goes to the organizers. The design lists it both on the Event's settings and on the Date poll (see [Open](#open)).
- **Availability:** a participant's answers to a date poll's options: yes or no in Discord, yes, if needed or no in the web grid. Domain events `AvailabilitySubmitted`, `AvailabilityChanged`.
- **Ballot:** one Person's availability in one date poll; a date poll holds one per Person. Casting it is voting.
- **Bring back:** an organizer undoing a removal, at any time: the participant gets back the status they had before it (one removed while Declined comes back Declined, off the **roster**). Never for a participant who withdrew, who comes back only on their own (see **Participation**). Bringing back one who was Going is refused while their return, with their plus-ones, would take the **headcount** past the **maximum headcount**. Only the maximum headcount limits it, never whether the Event accepts new attendees: one removed while Going comes back Going even while it does not, if the headcount stays within the maximum headcount. `ParticipantReinstated`.
- **Call for interest:** an Event published with no date yet, to see who would come. Its status is Gauging interest.
- **Commitment deadline:** the date by which people who are only Interested should confirm Going. Once it passes (`CommitmentDeadlinePassed`) they stay listed but are left out of headcount and splits.
- **Date option:** one candidate date of a date poll. The chosen date is always one of them.
- **Date poll** (aggregate): options, deadline, auto-accept flag, one ballot per Person. Votes count only while it is open. Domain events `DatePollOpened`, `DatePollClosed`, `DateChosen`.
- **Draft:** an Event before it is published, private to its organizers. `EventDrafted`. Also the first lifecycle status.
- **Draft request:** the request that drafted an Event, kept for good under its **idempotency key**, with what it asked as asked, so a retry gets that Event and another request under the key is refused. Code: `Server.EventPlanning.Domain.DraftRequest`, table `event_planning.draft_requests`.
- **Duration:** how long an Event lasts once it starts, in minutes, from 1 minute to 30 days; part of its **schedule**. Code: `Server.EventPlanning.Domain.EventDuration`, `duration_minutes`.
- **Event** (aggregate): the gathering people plan together, identified by its **EventId**. Holds organizers, title, description, schedule, place, status, commitment deadline, settings (auto-accept, require payment confirmation, **accepting new attendees**, **accepting new plus-ones**, **maximum headcount**), invite links and its forum post reference; it belongs to the Discord server whose forum it is posted in. In prose, "event" alone always means this. Code: `Server.EventPlanning.Domain.Event`, table `event_planning.events`; the `Event` API schema, which also names its `organizers`; in the bot `Bot.Discord.Domain.Event`.
- **Event lifecycle statuses:** where an Event is. API values in brackets.
  - **Draft** (`draft`): private to its organizers until published.
  - **Gauging interest** (`gauging_interest`, optional): a call for interest, no date yet.
  - **Picking a date** (`picking_a_date`, optional): a date poll is open.
  - **Scheduled** (`scheduled`): the date is fixed; confirmations, commitment deadline, preparation, expenses.
  - **Took place** (`took_place`): the date has passed; remaining expenses are recorded.
  - **Settling up** (`settling_up`, only if expenses exist): transfers are proposed, then **closed**.
  - **Done** (`done`): the post is closed and locked (`EventArchived`).
  - **Cancelled** (`cancelled`): reachable from any status before Took place.
- **Event time zone:** the IANA time zone (such as `Europe/Paris`) the organizer stated an Event's start in; part of its **schedule**. Code: `Server.EventPlanning.Domain.TimeZone`, `time_zone`.
- **Forum post reference:** where a published Event is posted: the forum channel, fixed when it is published (a later `/setup` that picks another forum does not move it), and its forum post, once the bot records the post it created there; the first post recorded stays. A draft has none. Code: `Server.EventPlanning.Domain.ForumPostReference` (`forum_channel_id`, `forum_post_id` on `event_planning.events`); the `EventForumPost` API schema, the Event's `forum_post`; `recordEventForumPost`; in the bot `Bot.Discord.Domain.EventForumPost`.
- **Headcount:** the people counted for an Event: its **attendees** and their **plus-ones**. Capped by the Event's **maximum headcount**, if it has one.
- **Host participant:** the participant a plus-one is attached to; the plus-one's shares fall on them.
- **Idempotency key:** the key a client gives each draft it sends, unique per acting Person, so a request it retries drafts once. The bot sends `discord-interaction:` and the form submission's interaction ID. Code: `Server.EventPlanning.Domain.IdempotencyKey`, `idempotency_key`.
- **Invite link:** a link an organizer creates so a **web-only Person** can join (`JoinedByInviteLink`); it can be revoked. `InviteLinkCreated`. Expiry and limits are an open question.
- **Maximum headcount:** an Event setting the organizers set: the most people its **headcount** may hold, attendees and their plus-ones, none by default. Confirming Going, or adding plus-ones, is refused when it would take the headcount past it: a participant Going with two plus-ones counts as three in the headcount. The organizers cannot set it below the current headcount: the headcount has to come down first, for example by attendees withdrawing or being removed. Once it is reached, the Event no longer accepts new attendees.
- **Mode:** how an Event starts, chosen in the creation form: call for interest, fixed date, or poll.
- **Participation** (aggregate): one Person's part in one Event: status, number of plus-ones with optional names. Having one, whatever its status, makes the Person a **participant**. A participant who declined comes back the way anyone joins: Interested, then Going (`InterestDeclared`, `AttendanceConfirmed`). One who withdrew comes back the same way, and only on their own, while the Event **accepts new attendees**; once it no longer does, it is up to the organizers to make it accept new attendees again, and they cannot bring back a participant who withdrew. A participant the organizers removed comes back only when an organizer **brings them back** (`ParticipantReinstated`), at any time, with the status they had before the removal. A participant who withdrew or was removed after having been Going keeps their **shares**, off the roster or back on it, and still settles up; while off the **roster** they do not RSVP, vote or claim tasks, except to come back as above. Code: `Server.EventPlanning.Domain.Participation`, table `event_planning.participations`, identified by its EventId and PersonId; the `Participation` API schema. So far it holds the Interested status only, with no plus-ones. Statuses:
  - **Interested:** on the roster, not yet committed (`InterestDeclared`). Declaring interest is refused for a draft, and once the Event took place, is settling up, done or cancelled; a Person already Interested is answered the same, with nothing recorded. Code: `Server.EventPlanning.Application.DeclareInterest`, `declareInterest`, whose 409 is the `DeclareInterestConflict` API schema; the domain event `Server.EventPlanning.Domain.InterestDeclared`, the `InterestDeclared` and `InterestDeclaredData` API schemas, carrying the EventId and the PersonId; the status card's Interested button (`declare_interest`), `Bot.Discord.Infrastructure.DeclareInterestButton`; `interested` in the `Event` API schema's `participation_counts`.
  - **Going:** committed, counted in headcount and cost splits; possible only once the Event is Scheduled, while it accepts new attendees, and never past its **maximum headcount** (`AttendanceConfirmed`); a participant the organizers **bring back** returns Going if they were Going when removed, even while it does not accept new attendees, but never past its maximum headcount.
  - **Declined:** answered Can't make it (`ParticipationDeclined`).
  - **Withdrawn:** withdrew from the Event (`ParticipantWithdrew`). The participation is kept, not deleted: they stay a participant.
  - **Removed:** taken off by an organizer (`ParticipantRemoved`).
- **Plus-one:** someone who comes with a participant, held as a count (with optional names) on the host's Participation: not a Person, so not a participant. Counted in headcount while its host is Going, so adding one is refused when it would take the headcount past the **maximum headcount**. Adding one is also refused while the Event does not **accept new plus-ones**, but plus-ones already held stay: their host confirms Going with them even then, within the maximum headcount. `PlusOnesChanged`.
- **Publish:** making a draft visible to everyone, by one of its organizers: it fixes the forum channel of its **forum post reference**, records `EventPublished`, from which the bot creates the event post with its status card and a tag. A draft with a start becomes Scheduled, one without Gauging interest. A draft whose start has passed is refused, by the same rule as drafting (a start before the current instant), and stays a draft, from which its organizers can **draft again**; a draft with no start has none to pass. Code: `Server.EventPlanning.Application.PublishEvent`, `publishEvent`; the setup card's Publish button (`publish_event`), `Bot.Discord.Infrastructure.PublishEventButton`.
- **Roster:** the participants of an Event who are Interested or Going. It starts when someone clicks Interested; there is no invited list. Event Planning publishes it to the other core contexts. Domain event `RosterChanged`, not recorded yet: so far a Person joins the roster only by declaring interest, which records `InterestDeclared`.
- **RSVP:** a participant's answer about attending: Interested, Going, or Can't make it.
- **Schedule:** when an Event takes place: its **start**, its **duration** and its **event time zone**, or none while it has no start yet (a call for interest, a date poll). Code: `Server.EventPlanning.Domain.Schedule`; the `EventSchedule` API schema; in the bot `Bot.Discord.Domain.EventSchedule`.
- **Start:** when an Event begins: stated on the wall clock of its **event time zone**, kept as a UTC instant. A start the zone's clocks skip, or one in the past, is refused. Code: `starts_at` (the instant), `starts_at_local` (as stated).

## Preparation

[Design: Aggregates](design.md#aggregates), [Event timeline](design.md#event-timeline)

- **Assignee:** the Person a task is assigned to or who claimed it.
- **Claim:** a participant on the **roster** taking an open task; only people Interested or Going can. `TaskClaimed`. An organizer assigns instead (`TaskAssigned`).
- **Info request** (aggregate): a question an organizer asks everyone on the **roster** (diet, car seats, arrival time), with an answer type and one answer per Person, editable until the Event takes place. `InfoRequested`, `InfoProvided`.
- **Task** (aggregate): something to prepare, of a kind (**item**, **booking** or **chore**), with quantity, assignee, due date, status and an optional linked expense. Statuses: **Open**, **Claimed**, **Done**. `TaskAdded`, `TaskCompleted`.
- **Unclaimed task:** an Open task near its due date, flagged to the organizers and in the digest. `UnclaimedTaskFlagged`.

## Expenses and Settlement

A core subdomain, modeled by the Expenses and Settlement bounded context. [Design: Aggregates](design.md#aggregates), [Event timeline](design.md#event-timeline)

- **Amendment:** a change to an expense, recorded with who, when, before and after. Expenses are never edited in place. Who may make one: see **Expense**. `ExpenseAmended`.
- **Audit log:** the append-only record of an Event's expense changes, held by its ledger. The audit view shows it with the roster changes.
- **Balance:** how much a Person is up or down in an Event. Derived from the ledger, never stored; balances always sum to zero.
- **Beneficiary:** a Person an expense is shared by, with their head count.
- **Closed** (transfer): a transfer that is Confirmed or Waived, or Sent when the Event does not **require payment confirmation** (the default). The Event is settled when every transfer is closed (`EventSettled`). Whether a transfer closed as Sent can still be disputed, and which status a Disputed transfer closed as moderation gets: see [Open](#open).
- **Creditor:** the Person a transfer is owed to. Only they confirm, dispute or **waive** it.
- **Debtor:** the Person who owes a transfer. Only they mark it sent.
- **Expense** (in the ledger): what a payer spent for others: payer, amount, split method, beneficiaries and their head counts. Shares sum to the amount. Only its **payer**, the organizers, the **bot admin** and the **Janus admin** may edit or **void** it. `ExpenseRecorded`. An expense changed after **Settle up** keeps the existing transfers as they are; Janus proposes new transfers for the difference the change creates, and a debtor who disagrees is a matter of moderation for the organizers.
- **Ledger** (aggregate): one per Event: expenses, transfers, audit log.
- **Payer:** the Person who paid an expense; they may edit or **void** it.
- **Reassign shares:** the organizers changing who owes a share, any share and not only a removed Person's, every change kept in the audit log. `ExpenseSharesReassigned`. What a reassignment after Settle up does: see [Open](#open).
- **Require payment confirmation:** an Event setting: a Sent transfer is **closed** only once the creditor confirms it (or waives it). Off by default: marking it sent closes it.
- **Settle up:** an organizer's action that proposes the fewest **transfers**, one payment from a debtor to a creditor each, that bring every **balance** to zero. `SettlementProposed`. The Event is settled when every transfer is **closed** (`EventSettled`).
- **Share:** the part of an expense a beneficiary owes. A participant who withdrew or was removed after having been Going keeps their shares, off the roster or back on it, and still settles up, until the organizers **reassign shares**.
- **Split method:** how an expense is divided: **equal**, **by shares** or **exact**. Uneven splits are done in the web app.
- **Transfer** (in the ledger): one payment from a **debtor** to a **creditor**, with an amount, proposed by **Settle up**. Statuses: **Proposed**; **Sent** when the debtor says they paid; then **Confirmed** or **Disputed** by the creditor; **Waived** when the creditor forgives it ("It's on me"), so nobody fakes a payment. A Disputed transfer leaves Disputed when the debtor, the creditor and the organizers agree (for example the creditor confirms or waives it after all, or the organizers close it as moderation, audited), or when the **bot admin** or the **Janus admin** closes it as moderation, audited. Janus helps people settle and does not guarantee that everyone paid: it records, it does not arbitrate. `TransferMarkedSent`, `TransferConfirmed`, `TransferDisputed`, `TransferWaived`. Two points on closing a transfer are undecided: see [Open](#open).
- **Void:** cancelling an expense, kept in the audit log. `ExpenseVoided`. Who may void an expense: see **Expense**.
- **Waive:** a creditor forgiving a transfer ("It's on me") rather than have the debtor fake a payment; the transfer becomes Waived, and so **closed**. `TransferWaived`.

## People, identities and roles

[Design: Aggregates](design.md#aggregates), [Roles](design.md#roles), [Bot and server communication](design.md#bot-and-server-communication) (Acting Person)

- **Acting Person:** the Person a request acts for, named by PersonId (`acting_person_id`). The bot sends the Person its interaction runner resolved, the web app the Person of its signed-in session. A request may act for no Person (the bot's domain event handlers); it then sees published events only. Code: `Server.Identity.Domain.Actor` is the acting Person with the Discord server they act in and their admin rights, built per request and never stored; the bot resolves it with `Bot.Discord.Application.ResolveActingPerson`.
- **Admin rights:** the fact that a Discord member holds the Administrator permission in the Discord server they act in (the owner always does). Read by the bot from each interaction, never stored; only the bot's API token may state it. Code: `DiscordServerContext.administrator`, `Actor.administrator?`, `DiscordMember.discord_server_admin?`.
- **Bot admin** (role, every Event): the moderation role on any Event. May take every moderation action there (see [Open](#open)), such as editing or voiding any expense or closing a Disputed transfer as moderation; not involved in normal operation; every action audited, like anyone's. The **Janus admin** may do all of it too; the two stay separate roles even when one human holds both.
- **Co-organizer:** an organizer named by another organizer (`CoOrganizerNamed`), with the same rights.
- **Discord member:** a Discord user acting in a Discord server, or in a direct message. The Discord side of a Person. Code: `Bot.Discord.Domain.DiscordMember`.
- **Discord server admin** (role, one Discord server): a Discord member with Discord's Administrator permission there, so with **admin rights**. Configures that Discord server's **server settings** (the forum channel with `/setup`, the **notice channel**, defaults for new events). No organizer right on an Event they do not organize: like anyone, they are an organizer only of an Event they drafted or were named co-organizer of. Outside any Discord server, as in a direct message, nobody is Discord server admin. Code: `DiscordMember.discord_server_admin?`, `Server.Identity.discord_server_admin?/2`, the API role value `discord_server_admin`. Never "server admin" or "admin" alone.
- **Discord user ID:** a Discord user's snowflake, carried as its decimal string. Code: `Server.Identity.Domain.DiscordUserId`; stored on `identity.discord_accounts`.
- **Display name:** the name a Person goes by. A Discord member's Person starts with their Discord global display name, or their username when they set none. Code: `Server.Identity.Domain.DisplayName`.
- **Janus admin** (role, the installation and every Event): the highest authority in Janus. Operates the Janus installation: **parked stream messages**, frozen Events (see [Open](#open)), restores, retention. May also take every moderation action on any Event (see [Open](#open)): everything the **bot admin** may, such as editing or voiding any expense or closing a Disputed transfer as moderation; every moderation action audited, like anyone's. A separate role from the bot admin even when one human holds both. Runs the Janus admin functions of `Server.Release` with `bin/server eval`. Never called "operator".
- **Linked identity:** a way a Person signs in or is recognized: a Discord account, an email with sign-in link, or a passkey. A Person has at least one, and none is linked twice. Code: `Server.Identity.Domain.DiscordAccount`.
- **Merge:** linking a second identity that belongs to another Person, which merges the two Persons into one and keeps both histories. `IdentityLinked`, `PersonsMerged`.
- **Organizer** (role, one event): runs an Event: picks the date, sets deadlines and settings, assigns tasks, removes participants, brings back a participant the organizers removed (see **Bring back**), edits or voids any expense, reassigns shares, settles up, closes a Disputed transfer as moderation (audited), cancels. An Event has at least one; the first is the Person who drafted it (`organizer_ids`).
- **Participant** (role, one event): a Person with a **Participation** in an Event, whatever its status. On the **roster**, they RSVP, vote, claim tasks, answer questions, add expenses and edit or void those they paid, mark the transfers they owe as sent, and confirm, dispute or waive those owed to them. Off the roster, a participant still edits or voids the expenses they paid; one who withdrew or was removed after having been Going also still settles up (keeps their shares, marks the transfers they owe as sent, confirms, disputes or waives those owed to them), but does not RSVP, vote or claim tasks. A participant off the roster who owes or is owed money sees the **balance sheet** and the **audit view**. Anyone may click Interested, even once the Event no longer accepts new attendees, but a participant who withdrew comes back on their own only while the Event accepts new attendees, and one the organizers removed only when an organizer brings them back. See [Open](#open) for what a participant off the roster who neither owes nor is owed money keeps.
- **Person** (aggregate): someone using the app, independent of Discord: internal ID, display name, linked identities, notification preferences. Registered on a Discord member's first interaction with the bot. Code: `Server.Identity.Domain.Person`, table `identity.persons`.
- **Person's time zone:** the IANA time zone a Person lives in, a preference, none until given. Each Event they draft remembers its zone as theirs (a retried draft only when they have none yet), and it prefills their next form. Not an Event's **event time zone**. Code: `Server.Identity.Domain.TimeZone`, `identity.persons.time_zone`.
- **Role check:** Identity and Access answering which roles an actor holds; every other context asks it. Code: `Server.Identity.Domain.RoleCheck`.
- **Web-only Person:** a Person with no Discord identity, who joined by invite link and email sign-in (`JoinedByInviteLink`). Sees only the Events they joined by invite link, while a Discord member sees the Events of their Discord server's forum: an access rule, not a kind of Person. Someone who opens an invite link and does not sign in is not stored. Never called a guest, nor a web-only user.

## Bounded contexts and layers

[Design: Bounded contexts](design.md#bounded-contexts), [Architecture](design.md#architecture), [Code quality](design.md#code-quality)

- **Action Inbox and Notifications** (supporting): action list, digest schedule, notification preferences, delivery. Consumes domain events; decides nothing. No code yet.
- **Bounded context:** one of the six contexts below; each is one module of the server, with one Postgres schema named after it.
- **Core context:** one that holds the rules: Event Planning, Preparation, Expenses and Settlement. The other three are supporting.
- **Core subdomain:** a part of the problem the project exists to solve, not of its code; a **bounded context** is the model and code boundary that models it. Expenses and Settlement is one, modeled by the Expenses and Settlement bounded context.
- **Discord Integration** (supporting, anti-corruption layer): forum posts, tags, status card rendering, buttons and forms, button-ID routing, server settings, post-membership sync. Turns interactions into domain commands and domain events into Discord messages. Code: `Bot.Discord` in the bot; `Server.DiscordIntegration` in the server, schema `discord_integration`.
- **Event Planning** (core): Event, date poll, participation, plus-ones, invite links. Code: `Server.EventPlanning`, schema `event_planning`; so far it drafts, publishes and reads events, records their posts, and declares interest.
- **Expenses and Settlement** (core): the bounded context that models the Expenses and Settlement core subdomain: ledger, expenses, transfers, audit log. No module yet.
- **Identity and Access** (supporting): Persons, sign-in, identity linking and merging, role checks. Code: `Server.Identity`, schema `identity`.
- **Layers:** each context's `Domain`, `Application` and `Infrastructure` boundaries, checked by the `boundary` library.
- **Preparation** (core): tasks, info requests. No module yet.
- Not a context: the **domain events platform** (`Server.DomainEvents`, schema `domain_events`), a platform boundary beside the repository; the **web app**, a second client of the same application layer.

## Applications

[Design: Tech stack and quality](design.md#tech-stack-and-quality), [Deployment](design.md#deployment)

- **API token:** the secret each client sends to the server; the bot and the web app each have their own. Only the bot's may state a Discord server context.
- **Bot:** the Discord bot process (`apps/bot`, release `bot`). The only part that talks to Discord; holds no state of its own; reaches the server only over HTTP through the generated client.
- **Client:** an application that calls the server's API: the bot or the web app.
- **Scheduler:** the server's timed jobs: poll and commitment deadlines, digests, "event took place".
- **Server:** the Janus server application (`apps/server`, release `server`): holds every rule, serves the HTTP API and the domain event stream. Never a Discord server.
- **Web app:** the SvelteKit app (`apps/web`), the second client of the server, for what does not fit Discord.

## Discord side

[Design: Forum layout](design.md#forum-layout), [Commands](design.md#commands), [Cards and controls](design.md#cards-and-controls), [Architecture](design.md#architecture) (Button IDs, Interactions)

- **Action** (of a button or a form): the lowercase snake case name a button or a form carries, such as `new_event` or `draft_event`. Once posted, never renamed, removed or given another meaning. A form's actions and a button's are routed apart, so a form's action may share the name of the button action that opens it, as the Draft again form's `draft_again` does: one name, two actions, neither a second meaning of the other.
- **Button ID:** what a button stands for, encoded in its Discord custom ID: `<action>`, or `<action>:<event_id>` for a button tied to an Event. So far: the Start here post's `new_event` and `my_to_do_list`, tied to no Event; the setup card's `refresh_setup_card`, `publish_event` and `draft_again`, and the status card's `declare_interest`, tied to theirs. Code: `Bot.Discord.Domain.ButtonId`.
- **Chat-channel notice:** the optional one-line "new event" message with a link, posted in the **notice channel** a Discord server admin chooses.
- **Discord server:** a Discord guild where the bot is installed. Code: `DiscordServerId`, `discord_server_id`; `guild_id` in Nostrum's terms; `server_id` on `DiscordMember`.
- **Discord server context:** the Discord server a member acts in and their admin rights, as the bot states them with a request. Code: the `DiscordServerContext` schema, the `server` request field.
- **Draft again:** drafting a new Event from a draft whose start has passed, which cannot be published and whose start cannot be changed yet: the Draft again button (`draft_again:<event_id>`), on the private reply to a Publish refused for that reason and on such a draft's setup card, opens the New event form prefilled with the draft's title, description, duration and time zone, the start left to type, under its own custom ID, `draft_again:<event_id>`, tied to the draft. Its submission is drafted as a New event submission is: a new draft, with its own EventId and setup card; the draft drafted again from stays a draft. A refused submission's Try again is the Draft again button of the same draft, which opens the form prefilled from the draft again, not from what was typed. Only the draft's organizers draft again from it; for anyone else, or once it is no longer a draft, the button no longer works. Code: `Bot.Discord.Infrastructure.DraftAgainButton`; `getDraftAgainDefaults`, the `DraftAgainDefaults` API schema; `Server.EventPlanning.Application.GetDraftToDraftAgain`.
- **Event post:** the forum post of one Event. Title is the event's title; first message is the status card; replies are milestones, digests, mentions and chat. Its ID is the second half of the Event's **forum post reference**.
- **Following:** a Person following a forum post, so mentions reach them. Clicking Interested or Going makes them follow it.
- **Form:** a pop-up form (Discord's modal) of at most five fields, which a click opens as its first answer; its submission is an **interaction**. It carries an **action** in its custom ID, as a button does, under the same rules: the New event form's is `draft_event`, and the Draft again form's `draft_again:<event_id>`. Code: `Bot.Discord.Domain.DraftEventForm`, `Bot.Discord.Infrastructure.ModalHandler`, `ModalRouter`. Say "form" in prose; "modal" only when quoting Discord's API or Nostrum.
- **Forum channel:** the Discord forum channel the bot posts events in, one per Discord server, set with `/setup` and locked so only the bot creates posts and sets tags. Code: `ServerSettings.forum_channel`, `ChannelId`, `Bot.Discord.Domain.Forum`; the lock is `ForumLock`.
- **Forum post:** a post of the forum channel, which Discord's API calls a thread. It has a title, tags and messages, and can be closed or locked. Code: `Bot.Discord.Domain.ForumPost`.
- **Interaction:** a click, a form's submission or a slash command the bot handles: acknowledged first, then the acting Person is resolved, then the work is done. The **interaction runner** calls those steps in that order. How it ended, its **interaction outcome**, is logged once it ends.
- **Interaction outcome:** how an interaction ended: done, refused (the member was answered with a refusal, and why), its answer failed (Discord refused the answer to the member), whether its answer arrived is unknown (the call that answers crashed, so the bot stopped waiting), not acknowledged, or crashed. Code: `Bot.Discord.Infrastructure.InteractionOutcome`, logged by `Bot.Discord.Infrastructure.InteractionLog`.
- **Mention:** naming a Person in the event post, which notifies them and makes them follow it.
- **Message:** one Discord message, in a channel or a forum post.
- **New event defaults:** what the server suggests to prefill a member's New event form: so far the time zone, the **Person's time zone**, else that of the Event drafted last in the Discord server, else none. Code: `getNewEventDefaults`, the `NewEventDefaults` API schema.
- **Notice channel:** the optional channel a Discord server admin chooses for the **chat-channel notice**, part of the **server settings**. No code yet.
- **Personal event view:** see [Notifications and read models](#notifications-and-read-models).
- **Post marker:** the footer of an event post's status card, `Event ID <event_id>`, by which the bot, which holds no state, recognises the post of an Event it created but could not record, and the duplicates of the recorded post it deletes (its own posts titled as the Event that carry the marker). Code: `StatusCard.post_marker/1`.
- **Private card:** a card in a private reply. A snapshot: it can vanish, without a new click the bot can edit it only for 15 minutes, and it has a Refresh button.
- **Private reply:** a reply visible only to the Person who clicked or ran the command.
- **Server settings** (aggregate): how one Discord server is set up for the bot: forum channel, optional notice channel, defaults for new events (so far the forum channel only). One per Discord server, owned by Discord Integration and stored by the server. Code: `Server.DiscordIntegration.Domain.ServerSettings`, table `discord_integration.server_settings`.
- **Setup card:** the private card of the organizer who drafted or refreshed it, shown once an Event is drafted (`EventDrafted`), from which they publish it. It shows the event's title, description, schedule and duration, and that it is a draft only its organizers see (once it is past the draft, its status and where its event post is, or that the post is on its way), with a Publish button while it is a draft, a **Draft again** button in its place once the draft's start has passed when the card is drawn, and a Refresh button. Code: `Bot.Discord.Domain.SetupCard`.
- **Slash command:** a Discord command: `/event new`, `/event view`, `/events`, `/me`, `/setup`.
- **Snowflake:** Discord's 64-bit ID, carried as its decimal string with no leading zero.
- **Start here post:** the forum post the bot pins in the forum channel, tagged Start here, with the New event and My to-do list buttons. A rerun of `/setup` leaves one per forum. Code: `Bot.Discord.Domain.StartHere`. Also called the pinned post.
- **Status card:** the first message of an event post, public, edited in place: date or poll state, counts, open tasks, organizers, and the **post marker** as its footer. Never shows money. So far it shows the title, description, when, duration, the Interested count and organizers, with the Interested button (`declare_interest:<event_id>`) on every status the post is drawn for, and it is redrawn on each `InterestDeclared`; the Going and Declined counts come with the stories that add those statuses, and open tasks with tasks. Code: `Bot.Discord.Domain.StatusCard`, drawn by `Bot.Discord.Application.DrawEventPost`, and redrawn by `Bot.Discord.Infrastructure.InterestDeclaredHandler`.
- **Tabs:** the parts of the personal event view: Overview, Dates, Tasks, Money, and Organizer (organizers only).
- **Tags:** the labels on forum posts: Gauging interest, Picking a date, Scheduled, Settling up, Done, Cancelled, and Start here for the pinned post. All are moderated, so only the bot and moderators set them.

## Notifications and read models

[Design: Read models](design.md#read-models), [Notifications](design.md#notifications)

- **Action list:** per Person, everything waiting on them (pending votes, answers, tasks, transfers). Opened with `/me` or the My to-do list button; feeds digests, direct messages and emails. Say "action list" in prose; "My to-do list" is the button's label.
- **Audit view:** per Event, the ordered list of expense and roster changes, visible to the same people as the **balance sheet**.
- **Balance sheet:** per Event, who is up or down and by how much. Visible to the **roster**, to the organizers, and to every participant off the roster who owes or is owed money in the Event (holds a share, paid an expense, or has an open transfer); for one off the roster who neither owes nor is owed money, see [Open](#open).
- **Digest:** a summary in the event post, at most once a day per Event, only when something changed or a deadline is near.
- **Direct message:** a private Discord message from the bot to one Person; opt-in for most notifications.
- **Event list:** the Events in a Discord server with the viewer's status in each (`/events`).
- **Pending action:** one thing waiting on a Person, one line of their action list.
- **Personal event view:** the private card one Person sees for one Event, with the tabs their role allows (`/event view`).
- **Read model:** a view computed from the domain's state; the ones above and the status card.

## Domain events and the stream

[Design: Architecture](design.md#architecture) (Domain events), [Bot and server communication](design.md#bot-and-server-communication) (Envelope, Delivery, At-least-once, Handler failures)

- **At-least-once:** the stream's guarantee: the bot may see a domain event twice, so every handler is idempotent.
- **Checkpoint:** a consumer's saved position, the position of the last stream message it dealt with, kept by the server so the consumer resumes after it on restart. Code: `Server.DomainEvents.ConsumerPositions`, table `domain_events.consumer_positions`, `/api/domain-events/consumers/{consumer}/position`; in the bot `StreamCheckpoints`. Also called the consumer position.
- **Consumer:** a durable reader of the outbox, named after the API client that reads (the bot is `bot`).
- **Crash record:** the server's count of a consumer's crashes in a row at one position, with the last crash's error: at most one per consumer, started over by a crash at another position, cleared by a checkpoint saved at or past it or by clearing that consumer's checkpoint or every checkpoint (a reset, the fold), and deleted when it parks. Code: `Server.DomainEvents.StreamCrashes`, table `domain_events.stream_crashes`, `reportStreamCrash`; in the bot the `ParkedStreamMessages` port's `report_stream_crash`.
- **Dismiss:** a Janus admin's closing of a **parked stream message** they will not replay, with their name and a reason: the consumer never gets it again, nothing is deleted, the record stays for the audit trail. Status `dismissed`. Code: `ParkedStreamMessages.dismiss/4`, `Server.Release.dismiss_parked_stream_message/4`.
- **Domain command:** a request to change the domain's state, sent to the server over HTTP. Discord Integration turns interactions into domain commands.
- **Domain event:** a recorded fact about the domain, such as `EventDrafted`, `EventPublished`, `InterestDeclared`. Always written in full, never shortened to "event". The [Event timeline](design.md#event-timeline) lists them.
- **Domain event handler:** code that reacts to a domain event: in the server, an in-process handler (`Server.DomainEvents.Handler`), best effort; in the bot, a `DomainEventHandler` run for each stream message.
- **Domain event stream:** `GET /api/domain-events`, the server-sent events stream the bot reads, fed by the outbox. Code: `ServerWeb.DomainEventStream` in the server, `Bot.Discord.Infrastructure.DomainEventStream` in the bot. "The stream" for short.
- **Envelope:** the `DomainEvent` schema, a `oneOf` keyed by `type`, wrapping each domain event on the wire with `type`, `id`, `occurred_at` and `data`.
- **Envelope ID:** the envelope's `id`, the domain event's UUIDv7, the same on every delivery; consumers deduplicate on it.
- **Fold:** the server's start-up step that moves outbox rows carrying transaction IDs from another Postgres cluster into transaction 0, in sequence order, and clears every checkpoint.
- **Handler failure:** a domain event handler that raised, threw, exited, returned an error or timed out. Logged and counted, not retried; the position moves on.
- **Horizon:** the oldest transaction still open on the Postgres cluster. The stream serves only rows of transactions below it.
- **Keep-alive:** a comment the stream sends after 15 seconds without a write.
- **Outbox:** the `domain_events.outbox` table: one row per domain event, written in the command's transaction, with its transaction ID, sequence number, envelope ID, type, time and payload. Code: `Server.DomainEvents.Outbox`, `StoredEvent`.
- **Park, parked stream message:** to park is what the server does to a **stream message** on which a consumer's stream process crashed 3 times in a row at one position: it records it, with its domain event type, envelope ID and the Event it is about (copied from the outbox row), the error and the crash count, and saves the consumer's checkpoint at its position, so the consumer resumes after it. A parked stream message is `open`, `replaying`, then closed as `replayed` or `dismissed`; parking its position again reopens it, keeping its last dismissal for the audit trail and dropping a replay still pending. Not a **handler failure**, which is logged and moved past without parking. Code: `Server.DomainEvents.ParkedStreamMessages`, table `domain_events.parked_stream_messages`, `Server.Release.parked_stream_messages/0` (every consumer's) and `/1` (one consumer's); in the bot the `ParkedStreamMessages` port.
- **Payload:** the `data` of an envelope, the domain event's own schema (`RosterChangedData`): IDs and plain facts only.
- **Policy:** the automatic reaction to a domain event, as the Event timeline lists it.
- **Position:** where a stream message sits in the outbox, written `<transaction>-<sequence>` and sent in the SSE `id` field. Opaque to the bot, which sends it back unparsed. Code: `Server.DomainEvents.Position`.
- **Replay (of a parked stream message):** a Janus admin's request to hand a **parked stream message** to its consumer again, out of the stream's order and moving no checkpoint: the stream sends it once as `event: replay` with no `id` and with its replay number, and the consumer reports it handled (the record closes as `replayed`) or failed (it opens again), echoing the number: only the replay asked for last takes an outcome. Not the replay of the outbox a consumer without a checkpoint reads. Code: `ParkedStreamMessages.replay/4`, `Server.Release.replay_parked_stream_message/3`, `ParkedStreamMessageReplay`, `reportParkedStreamMessageReplay`.
- **Retention:** the hourly job that deletes outbox rows older than 30 days that every checkpoint has passed, always keeping the last row and the rows from the lowest open or replaying parked stream message on. Code: `Server.DomainEvents.Retention`.
- **Stall:** one transaction holding the stream back behind the horizon; warned about after 30 seconds by default.
- **Stream message:** one domain event as it travels on the domain event stream, with its position. The unit the bot handles, checkpoints, and skips, and the unit the server parks once it crashed the bot's stream 3 times in a row (see **Park**). A stream message with an `id` and no data moves the position past rows the server skipped.
- **Unknown domain event type:** a domain event type the bot's generated client does not know yet; the bot skips it (`:unknown_event_type`). The server likewise skips, for good, an outbox row with no `DomainEvent` variant.

## Open

Points the design leaves unclear. Ask before settling one.

- **Auto-accept's owner:** it is listed both in the Event's settings and as the Date poll's flag, and called a per-poll setting.
- **Dispute after a transfer closed as Sent:** a transfer is closed once Sent when the Event does not require payment confirmation (the default); whether its creditor can still dispute it, and what that does to `EventSettled` and the Event being Done, is not stated.
- **Disputed transfer closed as moderation:** the organizers, the bot admin and the Janus admin can close a Disputed transfer as moderation, but a **closed** transfer is only one that is Confirmed or Waived, or Sent when the Event does not require payment confirmation; which status, and which domain event, such a transfer gets is not stated.
- **Frozen Event:** the Janus admin's duties include frozen Events, but the design does not define a frozen Event.
- **Moderation actions:** the bot admin and the Janus admin may take every moderation action on any Event, but the design names only editing or voiding an expense and closing a Disputed transfer as moderation; whether removing or bringing back participants, reassigning shares or Settle up are moderation actions is not stated, nor whether the bot admin and the Janus admin see the balance sheet and the audit view of any Event.
- **Participants off the roster:** a participant off the roster (Declined, Withdrawn, Removed) who owes or is owed money sees the balance sheet and the audit view; what one who neither owes nor is owed money keeps, those two views included, is not stated, in particular for one who declined.
- **Share reassignment after Settle up:** what reassigning shares after **Settle up** does (`ExpenseSharesReassigned`) is not stated: the decided rule covers an expense that changes after Settle up (existing transfers kept, new ones for the difference), not a change of who owes a share.
- **Tag while Took place:** there is a tag for every lifecycle status but Draft (which has no post) and Took place; which tag the post carries while the Event is Took place is not stated.

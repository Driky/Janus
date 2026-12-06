# Event planner: Discord bot and web app design

Dec 3, 2026 · @Driky

The project's vocabulary, term by term, is in [Ubiquitous language](ubiquitous-language.md).

## Overview

A Discord bot and a web app let a group of friends plan an event together: find a date, see who is coming, split the preparation, and settle who owes whom. Each event is a post in a dedicated forum channel, and almost everything is done with buttons and private replies.

| Area | Decision |
| --- | --- |
| Layout | One forum channel per server. Each event is a post; its first message is a live status card. Tags show status. A pinned "Start here" post from the bot holds the New event and My to-do list buttons. |
| Control | Buttons, dropdowns and pop-up forms first. Commands only open things: `/event new`, `/event view`, `/events`, `/me`. |
| Privacy | Every personal reply is visible only to the person who clicked. Money never appears in the post. |
| Notifications | Mentions in the event post first, direct messages as opt-in, email for web-only Persons. At most one digest a day per event, and only when something changed. |
| Web app | Always linked, with a line saying it offers more control: full availability grid, uneven splits, long lists. |
| Roster | Starts when someone clicks Interested. There is no "invited" list. |
| Participants | A participant is a person with a participation in the event, whatever its status: a Discord member, or a web-only Person who joined by invite link. The roster is the participants who are Interested or Going; the attendees are those Going. A plus-one is not a participant: it is a count on its host's participation. |
| Commitment | Interested and Going are separate steps, with a commitment deadline. An event can start as a call for interest before anything is organised. |
| Date choice | The organizers pick by default. Auto-accepting the leading option is a per-poll setting; a tie falls back to the organizers. |
| Money | One ledger per event. A participant who withdraws or is removed after having been Going keeps their shares and still settles up; the organizers can remove people and change who owes any share. Every expense change is audited. |
| Payment confirmation | Marking a transfer as sent is enough by default. An event can require the creditor to confirm. |
| Roles | Organizer plus named co-organizers, Discord server admins, and the bot admin as last resort; the Janus admin operates the installation. |
| Install permissions | The bot's invite link asks for `292326296592`: View Channel, Send Messages, Embed Links, Manage Threads and Send Messages in Threads, which the bot gives itself on the forum (Discord lets a bot give, in an overwrite, only what it holds in the server), plus Manage Channels and Manage Roles to lock the forum ([finding](spikes/forum-bot-only-posts.md)), and Read Message History to list the forum's closed posts when it looks for its Start here post. The bot does not give itself Read Message History on the forum: a role that lacks it could not grant it, and setup would break. |
| Discord permission | The bot requests the Server Members permission so it can notice when someone leaves an event post. It is a toggle in the Developer Portal below 10,000 users who can see the app, and needs a Discord review past that, renewed every year ([finding](spikes/server-members-intent-review.md)). The feature can be switched off. |

## Event timeline

An event moves through six phases, from a call for interest to an archived post. Each row reads: who acts, how, the domain event recorded, and the automatic reaction.

| Phase | Actor | Action | Domain event | Policy |
| --- | --- | --- | --- | --- |
| Kick-off | Organizer | New event button or `/event new`, then a form: title, description, mode (call for interest, fixed date, or poll); a fixed date is a start on the wall clock of an IANA time zone and a duration | `EventDrafted` | Show a private setup card |
| Kick-off | Organizer | Publish | `EventPublished` | Create the forum post with the status card and a tag; optional one-line notice in the chat channel a Discord server admin configured |
| Kick-off | Organizer | Name co-organizers | `CoOrganizerNamed` | Grant organizer rights |
| Kick-off | Organizer | Create an invite link for web-only Persons | `InviteLinkCreated` | Link can be revoked |
| Date | Organizer | Add date options, deadline, auto-accept on or off | `DatePollOpened` | Schedule the deadline job |
| Date | Participant | Pick dates in a dropdown (yes or no), or use the web grid (yes, if needed, no) | `AvailabilitySubmitted`, `AvailabilityChanged` | Update the tally on the status card |
| Date | Organizer or system | Pick date, or deadline reached with auto-accept and a clear leader | `DatePollClosed`, `DateChosen`, `EventScheduled` | Ask everyone interested to confirm; a tie goes to the organizers |
| Date | Organizer | Set a fixed date directly | `EventScheduled` | Same confirmation request |
| Attendance | Anyone | Interested button | `InterestDeclared` | Add to the roster; make them follow the post |
| Attendance | Web-only Person | Open invite link, sign in by email | `JoinedByInviteLink`, `InterestDeclared` | Create a person with a web identity; someone who opens the link and does not sign in is not stored |
| Attendance | Participant | Going | `AttendanceConfirmed` | Count in headcount; eligible for cost splits |
| Attendance | Participant | Add or remove plus-ones | `PlusOnesChanged` | Adjust headcount; shares fall on the host participant |
| Attendance | Organizer | Set commitment deadline | `CommitmentDeadlineSet` | Remind people who are only interested before it passes |
| Attendance | System | Deadline passes | `CommitmentDeadlinePassed` | People still only interested stay listed but are excluded from headcount and splits; flag them to the organizers |
| Attendance | Participant | Can't make it, or Withdraw | `ParticipationDeclined`, `ParticipantWithdrew` | Release their tasks; keep their expense shares, which one who was Going still settles up; notify the organizers |
| Attendance | Organizer | Remove one person, or everyone not going | `ParticipantRemoved` | Offer to reassign their expense shares |
| Attendance | System | Someone leaves the event post | `PostLeft` | Message them: withdraw or stay in; no answer means they stay in, their status unchanged |
| Preparation | Organizer or participant | Add task (item, booking, chore) | `TaskAdded` | Show in open tasks |
| Preparation | Participant on the roster | Claim from a dropdown | `TaskClaimed` | Add to their action list |
| Preparation | Organizer | Assign | `TaskAssigned` | Notify the assignee |
| Preparation | Participant | Mark done, with optional cost | `TaskCompleted` | If a cost is given, prompt to record an expense |
| Preparation | Organizer | Ask a question (diet, car seats, arrival time) | `InfoRequested` | Add to the action list of everyone on the roster |
| Preparation | Participant | Answer | `InfoProvided` | Clear from their list |
| Preparation | System | Task unclaimed near its due date | `UnclaimedTaskFlagged` | Include in the digest; flag to the organizers |
| Money | Participant | Add expense: amount, what for, shared by | `ExpenseRecorded` | Recompute balances |
| Money | Payer, organizer or Discord server admin | Edit or void | `ExpenseAmended`, `ExpenseVoided` | Keep before and after in the audit log; recompute |
| Money | Organizer | Change who owes a share, any share, not only a removed person's | `ExpenseSharesReassigned` | Audit; recompute |
| Money | Organizer | Settle up | `SettlementProposed` | Tell each debtor privately what they owe and to whom |
| Money | Debtor | I've paid | `TransferMarkedSent` | Notify the creditor; done unless the event requires confirmation |
| Money | Creditor | Confirm or dispute | `TransferConfirmed`, `TransferDisputed` | When every transfer is closed: `EventSettled` |
| Closure | System | Event date passes | `EventTookPlace` | Prompt for remaining expenses; suggest settling |
| Closure | Organizer | Reschedule or cancel | `EventRescheduled`, `EventCancelled` | Ask for confirmations again; on cancel keep the ledger open if expenses exist |
| Closure | System | Settled, or no money involved | `EventArchived` | Set the Done tag; close and lock the post |
| Any time | Anyone | `/me` or My to-do list | none (read only) | Private list of pending votes, answers, tasks and transfers, each with its button |
| Any time | Web-only Person | Connect Discord in the web app | `IdentityLinked`, `PersonsMerged` | History carries over to the Discord identity |

## Domain model

The model rests on a person who is independent of Discord, an event with its roster, and one ledger per event. The shared kernel is three value types: `PersonId` (internal, never a Discord ID), `EventId`, and `Money` (amount and currency).

### Aggregates

| Aggregate | Holds | Main rules |
| --- | --- | --- |
| Person | Internal ID, display name, linked identities (Discord account, email with sign-in link, passkeys), notification preferences | At least one identity, and none linked twice. Linking a second identity merges two persons into one and keeps both histories. A member's first interaction with the bot registers their Person, with their Discord global display name (or their username when they set none, or one that is only whitespace) as display name; a Discord user ID is a snowflake, carried as its decimal string. The time zone a Person lives in is a preference (an IANA zone name, none until given): each event they draft remembers its zone as theirs, and it prefills their next New event form. With none, the zone of the event drafted last in the Discord server prefills it, a private draft included: the form shows a zone name only, tied to no event or Person, and once events are published nobody can tell whether it came from a draft, while leaving drafts out would leave the form empty until publishing exists. |
| Server settings | Forum channel, optional notice channel, defaults for new events | One per Discord server; setting the forum channel again replaces it. Owned by Discord Integration and stored by the server (the bot holds no state), in `Server.DiscordIntegration`. So far it holds the forum channel only; the other fields come with the stories that use them. |
| Event | Organizers, title, description, schedule, place, status, commitment deadline, settings (auto-accept, require payment confirmation), invite links, forum post reference | At least one organizer, the one who drafted it first. Status follows the lifecycle in the design model. The schedule is a start, a duration and the IANA time zone the organizer stated the start in, or none while the event has no start yet (a call for interest, a date poll). The organizer states the start on the wall clock of the zone; it is converted to a UTC instant once, with the zone's rules, and stored as that instant, with the zone and the duration, every date and time being stored in UTC. A start the zone's clocks skip (the gap of a daylight saving change) is refused, one they read twice takes the earlier instant, and a start before the current instant is refused. Should the zone's rules change before the event, the instant keeps its UTC moment, and the local time it shows moves. Drafting is idempotent: the client gives each draft a key, unique per acting Person, so a retried request drafts once. Only a draft is published, by an organizer or a Discord server admin of its Discord server; a draft with a start becomes Scheduled, one without Gauging interest, and publishing does not check whether the start has passed (that rule is drafting's). Publishing fixes the event's forum post reference: the forum channel its Discord server has then, for good, so a later `/setup` that picks another forum does not move it, and a Discord server with no forum channel yet refuses the publish. The post's ID joins the reference once the bot records the post it created there, the first post recorded winning; recording it records no domain event, since nothing reacts to it. The forum channel is set exactly when the event is past the draft, which a check constraint on the events table enforces: a draft cancelled before it is published has no forum channel, so the feature that lets a draft be cancelled must revisit that constraint. Owned by Event Planning, in `Server.EventPlanning`. |
| Date poll | Options, deadline, auto-accept flag, one ballot per person | Votes only while open. The chosen date is one of the options. A tie is never auto-accepted. |
| Participation | Person, event, status (Interested, Going, Declined, Withdrawn, Removed), number of plus-ones with optional names | A participant is the Person of a participation, whatever its status; the roster is the participants who are Interested or Going, and the attendees are those Going. Going is possible only once the event is scheduled. Plus-ones are not participants: they count in headcount (the attendees and their plus-ones) and their shares belong to the host participant. Re-entry is allowed. While Withdrawn or Removed, a participant no longer votes or claims tasks; one who withdrew or was removed after having been Going keeps their expense shares and still settles up. |
| Task | Kind (item, booking, chore), quantity, assignee, due date, status, optional linked expense | Only people who are Interested or Going can claim. |
| Info request | Question, answer type, one answer per person | Answers stay editable until the event takes place. |
| Ledger | Expenses, transfers, audit log, for one event | Balances are derived, never stored, and always sum to zero. A participant who withdrew or was removed after having been Going keeps their shares and still settles up. The organizers can change who owes which share, any share and not only a removed person's; every change is kept in the audit log. |
| Expense (in ledger) | Payer, amount, split method (equal, by shares, exact), beneficiaries and their head counts | Shares sum to the amount. Never edited in place: each change is an amendment recording who, when, before and after. |
| Transfer (in ledger) | From, to, amount, status (Proposed, Sent, Confirmed, Disputed) | Only the debtor marks it sent. Only the creditor confirms or disputes. Confirmation is required only if the event says so. |

### Roles

| Role | Scope | Can do |
| --- | --- | --- |
| Participant | One event | RSVP, vote, claim tasks (only while on the roster), answer questions, add expenses, edit their own expenses, mark and confirm their transfers. While Withdrawn or Removed, no longer vote or claim tasks; one who had been Going keeps their shares and still settles up |
| Organizer or co-organizer | One event | Everything a participant can, plus: pick the date, set deadlines and settings, assign tasks, remove participants, edit any expense, change who owes any share, settle up, cancel |
| Discord server admin | One Discord server | Configure server settings; act as organizer on any event in the Discord server |
| Bot admin | Everything | Last line of moderation on any event; not involved in normal operation. Every action is audited like any other. |
| Janus admin | The Janus installation | Operate it: parked stream messages, frozen events, restores, retention |

A member is Discord server admin of a Discord server when they hold the Administrator permission there; the server's owner always does, since Discord grants the owner every permission. Discord is the authority, and nothing about it is stored. The bot reads the right from each interaction (Discord Integration turns Discord's permissions into a plain fact: this member holds admin rights in this Discord server) and sends it with the request that resolves who is acting. Only the bot's API token may state admin rights; the server's web layer refuses them from any other client, in one plug every endpoint that takes a Discord server uses, since Identity and Access trusts the Discord server it is given. The role check of Identity and Access answers from that fact, for the Discord server the member acts in only, and every other context asks it. So a member who loses Administrator in Discord loses Discord server admin on their very next interaction, and outside any Discord server, as in a direct message, nobody is Discord server admin.

### Read models

- **Status card:** the first message of the forum post. Counts, date or poll state, open tasks. No money.
- **Personal event view:** the private card one person sees for one event, with the tabs their role allows.
- **Event list:** events in the server with the viewer's status in each.
- **Action list:** per person, everything waiting on them. Feeds `/me`, digests, direct messages and emails.
- **Balance sheet:** per event, who is up or down and by how much.
- **Audit view:** per event, the ordered list of expense and roster changes, visible to participants.

## Bounded contexts

Six contexts: three core ones that hold the rules, and three around them that translate, identify and notify.

```mermaid
flowchart LR
  subgraph Core
    EP["Event Planning<br/>event, date poll, participation,<br/>plus-ones, invite links"]
    PR["Preparation<br/>tasks, info requests"]
    EX["Expenses and Settlement<br/>ledger, expenses, transfers, audit log"]
  end
  IN["Action Inbox and Notifications<br/>(supporting)"]
  DI["Discord Integration<br/>(supporting, anti-corruption layer)"]
  ID["Identity and Access<br/>(supporting)"]
  EP -- roster --> PR
  EP -- roster and headcounts --> EX
  PR -- completed task with a cost --> EX
  EP -- domain events --> IN
  PR -- domain events --> IN
  EX -- domain events --> IN
  IN -- mentions, DMs --> DI
  IN -- email --> MAIL[(Mail provider)]
  DI -- domain commands --> EP
  DI -- domain commands --> PR
  DI -- domain commands --> EX
  ID -. resolves who is acting .- EP
  ID -. resolves who is acting .- PR
  ID -. resolves who is acting .- EX
```

Event Planning publishes the roster that the other two core contexts depend on. Every core context emits domain events that the inbox turns into to-do items and notifications, which go out through Discord or email.

| Context | Type | Owns | Relationships |
| --- | --- | --- | --- |
| Event Planning | Core | Event, date poll, participation, plus-ones, invite links | Upstream of the other core contexts |
| Preparation | Core | Tasks, info requests | Needs the roster; tells Expenses when a completed task has a cost |
| Expenses and Settlement | Core | Ledger, expenses, transfers, audit log | Needs the roster and headcounts; otherwise independent |
| Action Inbox and Notifications | Supporting | Action list, digest schedule, notification preferences, delivery by mention, direct message or email | Consumes domain events from all core contexts; decides nothing |
| Discord Integration | Supporting, anti-corruption layer | Forum posts, tags, status card rendering, buttons and forms, button-ID routing, server settings, post-membership sync | Turns Discord interactions into domain commands and domain events into messages. No Discord type crosses inward. |
| Identity and Access | Supporting | Persons, Discord sign-in, email sign-in links, passkeys, identity linking and merging, role checks | Used by every other context to resolve who is acting |

The web app is a second client of the same application layer as the bot, not a context of its own.

## Design model

One backend holds all the rules; the bot and the web app are thin clients of it, and the forum channel is a projection of its state.

### Forum layout

| Element | Content |
| --- | --- |
| Forum channel | One per server, locked so only the bot creates posts and sets tags; members can reply, react, follow posts and add people to them. `@everyone` is denied Send Messages on the forum (no new posts), every tag is moderated, a tag is required on every post, and the bot has its own overwrite allowing View Channel, Send Messages, Send Messages in Threads, Manage Threads and Embed Links ([finding](spikes/forum-bot-only-posts.md)) |
| Pinned post | "Start here", with New event and My to-do list buttons, tagged Start here since every post needs a tag. `/setup` posts and pins it once the server saved the forum. The bot holds no state and the server never hears of the post, so the bot finds it in Discord each time: a post it owns tagged Start here, open or closed. A rerun keeps the pinned one of those, else the oldest, reopens it if closed or locked (Discord clears the pin of a closed post), gives it the current title (only when it changed: Discord allows two renames in 10 minutes), text and buttons (or replaces it with a new post when a moderator deleted its first message, which can then never be edited), and deletes the others, so a rerun leaves one. Two setups of one forum at the same moment can each create a post, since each lists the forum before the other creates; the next `/setup` deletes the extra one. A forum pins only one post and Discord refuses a second, so another pinned post, such as a moderator's, is unpinned first; a post the bot does not own is never deleted. |
| Event post | Title = event name (cut to the 100 characters Discord takes, on whole graphemes, its trailing whitespace dropped; by characters when not even the first grapheme fits; the bot both creates and recognises its post by this one title). First message = status card, edited in place, whose footer is the post marker, `Event ID <event_id>`. Replies = milestones, digests, mentions and normal chat. The bot creates it in the forum fixed at publish, tagged with the status's tag, and records it on the server, which keeps the first post recorded. The bot holds no state, so a post it created but could not record is found again in Discord: a post the bot owns, titled as the event, created since the event (a post's snowflake and the EventId, a UUIDv7, both carry their creation time; a post that seems up to a minute older still counts, since Discord's clock and the server's may differ), open or among the most recently closed (one page; one closed long ago is not looked for), whose status card carries the event's marker. The creation time spares reading the first message of a recurring event's earlier posts of the same title. The title filter assumes the title has not changed since the post was created; the feature that renames events must revisit it. Duplicates (two bots that both created one during an overlapping deploy, a post a killed run left unrecorded) are swept: every run that reaches the recorded post lists the forum again and deletes the bot's other posts titled as the event, created since it and carrying its marker, among those it would look in, never the recorded post and never a post the bot does not own. A post Discord says is gone was deleted by another run's sweep meanwhile, and counts as unmarked or deleted. The sweep never fails a run whose post is drawn: a delete Discord refuses, or a sweep Discord refuses or that runs out of time, is logged as a warning, and the next run sweeps again. A run lists the forum at most twice (once to look, once to sweep, two calls each: the open posts and a page of the closed ones) and reads a post's first message at most once. A post Discord closed for quiet is reopened before it is redrawn, its lock left as a moderator set it; no status wants its post closed yet, and Done and Cancelled, which close it, will change this. A post a moderator deleted is left gone: the reference is first writer wins, and replacing a deleted event post is a later decision. |
| Tags | Gauging interest, Picking a date, Scheduled, Settling up, Done, Cancelled, plus Start here for the pinned post; all moderated, so only the bot and server moderators set them |
| Following | Clicking Interested or Going makes the person follow the post, so mentions reach them. The bot does it by editing the status card to mention them, then editing the mention away, never with the add-member call, which leaves a system line per person. Any mention of a person in the post also makes them follow it |
| Chat-channel notice | Optional one-line "new event" message with a link, in a channel a Discord server admin chooses |

### Commands

| Command | Private reply |
| --- | --- |
| `/event new` | Creation form, then the setup card (same as the New event button) |
| `/event view <name>` | Personal event view; the name autocompletes |
| `/events` | Event list with a dropdown to open one; optional, since the forum already lists events |
| `/me` | Action list across all events in the server |
| `/setup forum:<forum>` | Discord server admins only: Discord shows it, in servers only, by default to members with Administrator, a default a Discord server admin can widen under Server Settings > Integrations, so the bot refuses a member without admin rights before touching the forum, and the server, which takes the member's admin rights from the bot's token only, saves the forum only when the Identity and Access role check counts the member as Discord server admin of that Discord server. The Discord server admin picks an existing forum; the bot locks it as in Forum layout (its own overwrite first, then the `@everyone` deny, then the tags and the Require tag flag, which Discord refuses while every tag is moderated, so `Start here` stays unmoderated until the flag is on, and members whose role allows Send Messages could post with it meanwhile), then the server saves it as the Discord server's forum channel. The reply names the forum, or says what to fix: only Discord server admins can run it, a channel that is not a forum, a forum with too many tags for the bot's seven (Discord allows 20), or once someone added tags during the setup (the forum then partly locked), the bot still connecting (try again in a minute), a permission the bot lacks (View Channel to read the forum, Manage Roles and the five forum permissions for the overwrites, or an existing overwrite on the forum holding a permission the bot lacks, Manage Channels for the tags and flag), or a forum locked but not saved: the server could not be reached or failed (run it again), it does not count the member as a Discord server admin (ask one), or it refused the bot's token or the request (ask whoever runs the bot). A Discord server admin's tag named like one of the bot's takes the bot's spelling. Once saved, the bot posts and pins the Start here post (see Forum layout); should Discord refuse a step of it, the reply says the forum is locked and saved but the post could not be posted or pinned, names the permission to grant where Discord said one is missing (View Channel, Read Message History to list closed posts, Send Messages to create it, Manage Threads to pin, unpin, reopen or delete posts), or says another post got pinned meanwhile or that the Start here tag was renamed or deleted, and says running `/setup` again is safe and finishes it; the success reply links the post. Running it again is safe and replaces the forum channel; the forum picked before stays locked and keeps its Start here post, whose buttons keep working since they carry no event ID |

### Cards and controls

| Card | Visibility | Shows | Controls |
| --- | --- | --- | --- |
| Setup card | Private, the organizer who drafted or refreshed it | The draft's title and description, its start and end in its own zone, and its start with Discord timestamp markup in the viewer's own (so an organizer who typed the wrong zone sees the two disagree), its duration, and that it is a draft only its organizers see (once the event is past the draft, its status instead, and where its post is: the post once the server has its ID, else that it is on its way and Refresh shows it) | Publish while the event is a draft, then Refresh |
| Status card | Public, in the post | Date or poll state, counts (going, interested, declined), open tasks, organizers. So far: the title, the description, when (in the event's zone, and in the viewer's through timestamp markup; no date yet for an event without one), the duration and the organizers (a mention each, which notifies nobody inside an embed, or the display name of one with no Discord account), and the post marker as its footer. Counts and open tasks come with participation and tasks | Interested, Can't make it, Details, Open web app; none yet, each control comes with the feature that adds it |
| Overview tab | Private | Date, place, who is going, your status, your pending actions | Change RSVP, plus-ones, Refresh |
| Dates tab | Private | Options with tallies and your votes | Multi-select dropdown; link to the web grid for "if needed" answers |
| Tasks tab | Private | Open tasks, who has what | Claim dropdown, Add task form, Mark done form with optional cost |
| Money tab | Private | Your balance, who you owe, who owes you | Add expense form, I've paid, Confirm received, Dispute; link to the web app for uneven splits |
| Organizer tab | Private, organizers only | People interested but not confirmed, unclaimed tasks, unanswered questions, people who left the post | Pick date, Set deadlines, Ask a question, Co-organizers, Invite link, Remove participants, Settle up, Reschedule, Cancel |
| Action list | Private | One line per pending action | The matching button on each line |

Private cards are snapshots: they can vanish, and without a new click the bot can edit them only for 15 minutes. Each has a Refresh button, and every click is checked against current state. Lists longer than a dropdown's 25 options are paged, and always carry a link to the same view in the web app. A pop-up form holds at most five fields and cannot page a list: its "shared by" is a dropdown of the attendees with everyone selected, and past 25 attendees it offers only "everyone going" and leaves other splits to the web app.

### Notifications

| Situation | Channel |
| --- | --- |
| Pending actions for Discord participants | Mention in the event post that names people but not the action, with a button opening their private list |
| Money hand-offs ("Alex says they paid you") | Same mention; direct message as well if the person opted in |
| Daily digest | In the event post, at most once a day, only if something changed or a deadline is near |
| Poll about to close | One bump per event, in the post |
| Someone left the post | Direct message: withdraw or stay in. If blocked, shown on `/me` and flagged to the organizers |
| Participants who are web-only Persons | Email for everything above |

### Web app

- Sign-in: Discord login, or an emailed sign-in link with the option to register a passkey.
- Web-only Persons, who have no Discord identity, arrive through an invite link created by an organizer. Someone who opens an invite link and does not sign in is not stored.
- A web-only Person sees only the events they joined by invite link, while a Discord member sees the events of their Discord server's forum. This is an access rule, not a kind of Person.
- A web-only Person can connect a Discord account later; the two identities merge into one person.
- Holds the views that do not fit Discord: availability grid, task board, expense breakdown with uneven splits, settlement overview, audit log, event and server settings.

### Event lifecycle

1. **Draft:** private to its organizers until published.
2. **Gauging interest** (optional): a call for interest with no date yet.
3. **Picking a date** (optional): poll open.
4. **Scheduled:** date fixed; confirmations, commitment deadline, preparation and expenses.
5. **Took place:** remaining expenses are recorded.
6. **Settling up** (only if expenses exist): transfers proposed, sent and confirmed.
7. **Done:** post closed and locked.

Cancelled is reachable from any state before Took place. Other state sets: participation is Interested, Going, Declined, Withdrawn or Removed, with re-entry allowed; a task is Open, Claimed or Done; a transfer is Proposed, Sent, then Confirmed or Disputed.

### Architecture

- **Modular monolith:** one module per bounded context, talking through in-process domain events backed by an outbox table.
- **Bot process:** keeps a permanent connection to Discord, needed to see people leaving posts, and holds no state of its own: it keeps nothing on disk, and its position in the domain event stream, the one thing it needs across restarts, is held by the server, as a checkpoint per consumer (see Delivery).
- **Scheduler:** poll and commitment deadlines, digests, "event took place".
- **Storage:** one relational database, one schema per module, named after it (`identity` for Identity and Access, `discord_integration` for the server settings of Discord Integration, `event_planning` for Event Planning's events and the requests that drafted them), which the module's own migration creates. Every date and time is stored in UTC, with the IANA time zone it was stated in where it matters (an event's start). Ledger and roster changes are append-only for the audit trail.
- **Domain events:** a command's state change and its domain events commit in one transaction. Each domain event becomes a row of the `domain_events.outbox` table, with the ID of the transaction that recorded it, a sequence number that orders the rows of that transaction, and a UUIDv7 envelope ID, all three from Postgres. Appends take no lock, so commands that record domain events never wait on each other. In-process handlers run once the command has committed and are best effort: a node that dies between the commit and the dispatch loses them. An effect that must survive a crash reads the outbox instead. Each durable reader of the outbox saves its checkpoint, the position of the last row it dealt with, in `domain_events.consumer_positions`, and a retention job deletes the rows older than 30 days that every reader with a checkpoint has read, always keeping the last row and the rows from the lowest open or replaying parked stream message on. A reader whose process crashes on one row reports it; at the third crash in a row there the server parks that row for the reader, in `domain_events.parked_stream_messages`, and moves the reader's checkpoint past it, for a Janus admin to replay or dismiss.
- **Email:** a transactional mail provider for sign-in links and notifications to web-only Persons.
- **Button IDs:** each carries the action and the event ID, so buttons on old messages keep working after a restart. The custom ID is `<action>`, or `<action>:<event_id>` for a button tied to an event; buttons not tied to one, such as the pinned post's `new_event` (New event) and `my_to_do_list` (My to-do list), carry no event ID, and the setup card's `refresh_setup_card` (Refresh) and `publish_event` (Publish) carry their event's. A form's custom ID follows the same format and rules: the New event form's is `draft_event`. The action is lowercase snake case of at most 63 characters, so that with the colon and the 36-character UUID it fits Discord's 100-character limit. An action, once posted, is never renamed, removed or given another meaning: a changed behaviour gets a new action, and the old one keeps a handler unless it is retired on purpose. Each action is declared tied to an event or not, and a click whose action is unknown, whose custom ID is malformed, or whose event ID disagrees with its action (one on an action tied to no event, none on an event's action) is answered privately that the button no longer works; a form's submission the same way, that the form no longer works.
- **Interactions:** every interaction the bot handles, a click, a form's submission or a slash command, is acknowledged first, within Discord's 3 seconds, then resolves the acting Person, then does its work, in that order: a handler gives only its acknowledgement and its work, and one runner calls them in that order. An acknowledgement may read what it needs to build itself, with no side effect and a timeout that keeps it within the 3 seconds: the New event button's is the form itself (Discord opens a form only as a click's first answer), prefilled with the time zone the server suggests for the member, read with `getNewEventDefaults`, which registers nobody; that read is not the resolution of the Person. The build checks that every handler in the bot's tables implements its behaviour, and a test feeds every table handler an interaction and traces the order. A test over the compiled code, reading calls by name and `apply/3` of a literal function name, fails when any module but the runner resolves the Person (or skips the step that does for the use case or the server port beneath it), any but the runner and the custom ID routing the button and form routers share sends an interaction response (Nostrum's own call being made by the adapter the Discord API is wired to alone), or any module calls a table handler's callbacks by name. A call through a module held in a variable is matched by its function's name alone for resolving and responding, and is not seen for a handler's callbacks.
- **Status card edits:** coalesced per card, latest state wins: the first change after a quiet spell is published at once, later ones at most every 2 seconds, rendered from the current state when sent, one edit in flight per card, and at most 10 card edits per second for the whole bot. Discord lets a channel, so each forum post, take a burst of 5 edits, then 1 per second, and Nostrum answers a 429 by pausing all the bot's requests, interaction replies included, for up to 5 seconds ([finding](spikes/status-card-edit-rate.md)).

## Tech stack and quality

Elixir runs the server and the bot, SvelteKit with TypeScript runs the web app, and Postgres stores everything. The server's OpenAPI spec is the single contract: both clients are generated from it, and nothing merges if the spec and the clients disagree.

### Stack

| Layer | Choice | Notes |
| --- | --- | --- |
| Server | Elixir, Phoenix | Hosts the modular monolith, the scheduler and the HTTP API |
| Bot | Elixir, Nostrum | Independent release, deployable on its own server; talks to the server only through the generated Elixir client |
| Web app | SvelteKit, TypeScript, Vite+ | Talks to the server only through the generated TypeScript client |
| Database | Postgres 19 | One schema per module, as in Architecture |
| IDs | UUIDv7 | Time-ordered, so B-tree indexes stay compact; generated by Postgres `uuidv7()` or the Elixir `uniq` library. The Identity and Access context makes PersonIds in Elixir with `uniq`, in its repository, so a Person has its ID before it is stored, and never asks Postgres for one; Event Planning makes EventIds the same way |
| API contract | OpenAPI 3.0 via `open_api_spex` | Every request, response and error schema typed; spec written to `api/openapi.json`, which declares OpenAPI 3.0.0, the version `open_api_spex` 3.22.4 emits |
| Elixir client | `oapi_generator` | Generated package used by the bot |
| TypeScript client | `openapi-typescript` + `openapi-fetch` | Generated types used by the web app |

### Versions

Latest stable releases as of Dec 3, 2026; pin these when scaffolding, then let Renovate or Dependabot move them.

| Tool | Version | Note |
| --- | --- | --- |
| Erlang/OTP | 29 (29.0.6 patch) | [erlang.org](https://www.erlang.org/patches/OTP-29.0.6) |
| Elixir | 1.20.3 | Supports OTP 27–29 ([docs](https://elixir-lang.org/docs/)) |
| Phoenix | 1.8.17 | [hex.pm](https://hex.pm/packages/phoenix) |
| Nostrum | 0.10.4 | Last release March 2025; watch maintenance ([hex.pm](https://hex.pm/packages/nostrum)) |
| open\_api\_spex | 3.22.4 | Emits OpenAPI 3.0.0, so 3.1 features are not available ([hex.pm](https://hex.pm/packages/open_api_spex)) |
| oapi\_generator | 0.4.0 | [hex.pm](https://hex.pm/packages/oapi_generator) |
| uniq | 0.6.3 | [hex.pm](https://hex.pm/packages/uniq) |
| tz | 0.28.4 | IANA time zone database for Elixir's `DateTime`, in the server and the bot; its data is compiled in and never updated at runtime, so a newer database ships with a release ([hex.pm](https://hex.pm/packages/tz)) |
| boundary | 0.12.0 | [hex.pm](https://hex.pm/packages/boundary) |
| Credo | 1.7.19 | [hex.pm](https://hex.pm/packages/credo) |
| Dialyxir | 1.4.9 | [hex.pm](https://hex.pm/packages/dialyxir) |
| StreamData | 1.4.0 | [hex.pm](https://hex.pm/packages/stream_data) |
| PostgreSQL | 19 | Released 2026-11-19; 18.7 is the latest 18.x ([postgresql.org](https://www.postgresql.org/docs/release/18.7.0/)) |
| Node.js | 26 LTS | Pinned by `vp env` ([nodejs.org](https://nodejs.org/en/about/previous-releases)) |
| pnpm | 12.26.0 | npm registry |
| Vite+ | 1.9.0 | Bundles Vitest, Oxlint, Oxfmt, Rolldown |
| Vitest | 5.1.2 | Used through `vp test` |
| TypeScript | 6.0.3 and 7.0.2 | `typescript` stays on 6.0.3 because SvelteKit needs the JavaScript compiler API, which 7 no longer ships; 7.0.2 is installed as `@typescript/native` for `svelte-check --tsgo`, and `vp check` type-checks with Vite+'s own TypeScript 7 checker |
| Svelte | 5.60.0 | npm registry |
| SvelteKit | 3.4.1 | npm registry |
| svelte-check | 4.7.9 | Needs its `--tsgo` flag for TypeScript 7 ([README](https://app.unpkg.com/svelte-check@4.7.8/files/README.md)) |
| openapi-typescript | 7.13.0 | npm registry |
| openapi-fetch | 0.17.0 | npm registry |
| fast-check | 4.11.0 | npm registry |
| Playwright | 1.65.2 | npm registry |
| fallow | 3.53.0 | npm registry |
| dependency-cruiser | 18.9.0 | npm registry |
| lefthook | 2.2.4 | npm registry |
| Coolify | 4.7.10 | Auto-update off, so upgrades are deliberate ([changelog](https://coolify.io/changelog)) |

### Monorepo layout

```
apps/
  server/        Phoenix app, one context per bounded context
  bot/           Discord bot release
  web/           SvelteKit app
api/
  openapi.json   generated, committed
packages/
  client_ex/     generated Elixir client
  client_ts/     generated TypeScript client
compose.yaml     local Postgres for development and tests
lefthook.yml
mise.toml        pinned Erlang and Elixir
```

Elixir apps are separate Mix projects linked by path dependencies; TypeScript uses pnpm workspaces driven by Vite+: vp install for dependencies, vp run for cached, dependency-aware tasks, vp env to pin Node. `mix api.gen` regenerates the spec and both clients in one step.

### Testing

| Level | Elixir | TypeScript | Used for |
| --- | --- | --- | --- |
| Unit (TDD) | ExUnit | Vitest | Every domain rule, written test-first |
| Property-based | StreamData | fast-check | Invariants: ledger always balances, roster never exceeds capacity, deadlines ordered |
| Integration | ExUnit + Ecto SQL sandbox against real Postgres | Vitest against a running server | API endpoints, outbox delivery, bot command handling with Discord mocked at the Nostrum boundary |
| Contract | Spec validation of responses in controller tests | Type check against the generated client | Server never returns what the spec does not describe |
| End-to-end | None | Playwright | Main web flows: sign-in link, event page, commitment, ledger view |

### Code quality

- **Elixir:** `mix format --check-formatted`, Credo in strict mode, Dialyxir with PLTs cached, `mix compile --warnings-as-errors`.
- **TypeScript:** Vite+ is the toolchain. `vp check` runs Oxfmt, Oxlint and the type check in one pass; `vp test` runs Vitest; `vp build` builds with Rolldown. Settings for all of them live in each package's `vite.config.ts`. fallow adds dead-code and duplication checks, and `svelte-check` (run with --tsgo for TypeScript 7) covers types inside `.svelte` files.
- **Contract drift:** regenerate the spec and clients, fail if `git diff` shows any change.
- **Dependency direction (Elixir):** the `boundary` library, checked at compile time. Each bounded context declares `Domain`, `Application` and `Infrastructure` boundaries; `Domain` lists no dependencies, `Application` may use `Domain` only, `Infrastructure` and the Phoenix web layer may use both. A call across contexts must go through the target context's public API, and a wrong-way call fails compilation.
- **Dependency direction (TypeScript):** `dependency-cruiser` rules in `apps/web`: `src/lib/domain` imports nothing outside itself, only `src/lib/api` imports the generated client, routes never import infrastructure directly.
- **Hooks:** lefthook stays the only hook manager; Vite+'s own staged-file hooks (`vp config`, `vp staged`) are not installed, so the two never run twice.

### Git hooks (lefthook)

- **pre-commit:** formatters on staged files only, and, when a Mix project's `mix.exs` or `mix.lock` is staged, a check for unused `mix.lock` entries that compiles nothing, so commits stay fast.
- **pre-push:** the full gate, run in parallel per app: format checks, Credo, Dialyxir, boundary, fallow, dependency-cruiser, `svelte-check`, all unit, property and integration tests, contract drift. Playwright runs on pre-push only when `apps/web` changed.
- CI runs the same lefthook commands, since local hooks can be skipped with `--no-verify`.

### Decisions

- **Bot is an independent process.** It shares no code with the server except the generated Elixir client, and reaches the server only over HTTP. Moving it to its own server is a config change: the server's base URL and an API token.
- **Postgres in tests runs in Docker: Docker Compose locally, a service container in CI.** Both use the same pinned `postgres:19` image, so tests hit the same version as production. Testcontainers was set aside: the Ecto SQL sandbox already isolates each test in a rolled-back transaction, so a container per run adds 3–5 s of startup to every pre-push without adding isolation. `docker compose up -d db` starts it once and it stays up.
- **The Postgres image is pinned by tag and digest.** `compose.yaml` holds `postgres:19@sha256:...`, the one place to move it; the CI service container copies that reference, and both change in the same commit. A bare tag was set aside because `postgres:19` moves with every minor release and base-image rebuild, so two machines pulling it weeks apart could test against different builds. Locally the database listens on `127.0.0.1:5432` with user and password `postgres` (the Phoenix defaults, also used by the CI service container), and `mix ecto.create` creates the dev and test databases. Every clone and worktree shares that one Postgres, so the database names carry the checkout's folder name and a hash of its path (`janus_test_janus_1a2b3c4d`); a branch's migrations then never change the schema another branch tests against, and parallel pushes do not race on one database.

#### Bot and server communication

Only the bot talks to Discord; the server publishes domain events and never knows Discord exists. This keeps Discord an adapter at the edge, gives one process ownership of the bot token's rate limits, and lets another chat platform subscribe later without server changes.

| Link | Transport | Contract |
| --- | --- | --- |
| Discord → bot | Gateway WebSocket, via Nostrum | Discord's |
| Bot → server | HTTP commands | Generated Elixir client from OpenAPI |
| Server → bot | Server-sent events, fed by the outbox | Domain event payloads in the OpenAPI spec |
| Bot → Discord | Discord REST, via Nostrum | Discord's |

- **Domain event contract:** each domain event (`RosterChanged`, `EventCancelled`, …) is a schema in the OpenAPI spec, inside a `oneOf` envelope keyed by `type`, so both generators emit typed structs and the drift check covers them. The SSE transport is a thin hand-written layer that decodes into those types.
- **Envelope:** the `oneOf` is the `DomainEvent` schema (not `Event`, which names the gathering being planned). Every variant has the same four fields: `type`, the discriminator, equal to the schema's name; `id`, the domain event's UUID, which consumers deduplicate on; `occurred_at`; and `data`, the domain event's own payload schema (`RosterChangedData`). An outbox row's type, ID, time and payload map onto it field for field. Payloads carry IDs and plain facts only, so consumers reload what they need. The stream position, the SSE event ID, is a transport detail and stays out of the envelope.
- **Unknown domain event types:** the server deploys before the bot, so a client skips a domain event type it does not know yet; the Elixir client reports it as `:unknown_event_type` instead of failing the stream. The server, for its part, never sends an outbox row whose type has no `DomainEvent` variant, and moves the client's position past it (see Delivery), so such a row is skipped for good: adding the variant in a later deploy does not deliver it to a client that already resumed past it. A context therefore adds a domain event's variant before, or in the same deploy as, the code that records it.
- **Unknown roles:** a client ignores a role it does not know, so a new role can ship server first.
- **Acting Person:** the event endpoints, shared by both clients, name the Person who acts by their PersonId (`acting_person_id`), not by a Discord member as `setForumChannel` does, since a web-only Person has no Discord account. Reading an event may name no Person: the bot's domain event handlers act for none, and such a reader sees published events only. Publishing takes the Discord server context from the bot too, so a Discord server admin of the event's Discord server may publish it as organizer; recording an event's forum post is the bot's alone, as only it creates posts. The bot sends the Person its interaction runner resolved, which the runner hands every handler with the member (or the member alone when the server could not resolve the Person), the web app the Person of its signed-in session; both are trusted holders of their own API token. Admin rights still come from the bot alone: only its token may add the Discord server context (`server`), and the plug that every endpoint taking a Discord server uses refuses it from any other client.
- **Generating the Elixir client:** oapi_generator only generates schemas an operation uses, so `packages/client_ex` adds a generation step that makes every component schema reachable and writes the `DomainEvent` union and its type-to-module mapping from the discriminator (see `packages/README.md`).
- **Delivery:** the bot reads `GET /api/domain-events`, a `text/event-stream` behind the same API token as the rest of `/api`. Each stream message's `id` is its position in the outbox, one opaque token `<transaction>-<sequence>` that the bot sends back unparsed, and its data is one `DomainEvent` envelope. The outbox is read in the order of the transaction IDs, then of the sequence numbers within one transaction, and only the rows of transactions that have ended: those whose transaction ID is below the oldest one still open on the Postgres cluster, the horizon of the reading statement's own snapshot. A transaction that can still commit has an ID above every position already served, so a reader never meets a row behind its position, while ordering by sequence alone would skip the rows of a transaction that took a lower number and committed later. The order across transactions is therefore the order in which they took their IDs, at their first write, not the order in which they committed: a domain event can arrive before a domain event that caused it, when its transaction took its ID before the other one committed (a command that wrote first, then read what another command committed and recorded a domain event because of it). The domain events of one transaction keep their recorded order. A consumer must not infer cause from the order of domain events of different transactions; the bot's handlers redraw the current state and deduplicate on the envelope ID, so the order between transactions does not matter to them. The horizon costs latency, never stream messages: a row waits while any older transaction that wrote anything is still open, anywhere on the cluster, so any write transaction that overlaps a commit delays its rows until it ends, however short, a long one for as long as it runs, and a session left idle in a transaction or a prepared transaction never ended holds them back until someone ends it. Nothing wakes the stream when the older transaction ends if it recorded no domain event, so while a read finds rows held back the stream reads again soon, after 50 milliseconds, then twice as long each time it is still held back, up to the poll interval, and back to the poll interval once a read finds nothing held back. Each read says, in the same statement and at the cost of one more index probe, whether committed rows past the stream's position wait behind the horizon; a stream held back by one transaction for longer than a threshold (30 seconds by default) logs one warning per stall, naming its position, the horizon's transaction ID and how long it has been held, emits a telemetry event, and logs at info how long the stall lasted once that transaction has ended, so a stream that looks healthy but sends nothing has a visible cause. A stall is one transaction holding the stream back: when a read finds a younger horizon, the older transaction has ended and a new stall starts, with its own clock, so steady load, where each read is held back by a different short transaction, never warns, and a real stall after a warned one warns again. Setting `idle_in_transaction_session_timeout` on the database's roles is the Janus admin's mitigation for idle sessions; a prepared transaction must be ended by hand. The server must read the outbox from the primary, since a replica's snapshot does not give the primary's horizon. The bot reconnects with `Last-Event-ID` and resumes after the last stream message it handled; without the header, or with it empty (as some SSE libraries send it on their first connect), the stream replays the outbox from the start of what it retains, since replaying beats losing stream messages and handlers are idempotent, and a malformed one gets `400` rather than a silent restart. A bare sequence number, the ID an earlier server sent to a bot not yet redeployed, resumes in transaction 0, where every row recorded before transaction IDs were stored sits in its old order, so the bot misses nothing and at worst sees again the domain events recorded since, which it deduplicates. A header past the outbox's last position is still served, with a warning naming both positions. **Checkpoint:** the server keeps each consumer's position, so a bot restart (each deploy, each crash) resumes where it stopped instead of replaying the outbox: `GET`, `PUT` and `DELETE /api/domain-events/consumers/{consumer}/position`, behind the API token, where the consumer is the requesting client's own name (`bot`), any other getting `403`, so a typo cannot create a stale consumer and the web app cannot move the bot's checkpoint. The bot loads its checkpoint before its first connect, once per process, and does not connect until the load succeeds (reading from the start would replay everything), logging and retrying each failure with the reconnect backoff; a server that answers `404` serves no checkpoints. It saves its position, still an opaque token it never parses, synchronously after every stream message that moves it, before the next one; a failed save is logged and does not stop the stream, the next save carries a newer position, a quiet stream retries after 5 seconds, and a graceful stop saves once more; a position the server refused (a `4xx` other than `408` and `429`), which it would refuse again, is logged as an error and sent neither by that retry nor by the stop, only a newer position by the next stream message's save. The server refuses to save a position it would refuse as `Last-Event-ID` (`422` for a malformed one, `400` for another database's, `503` when the database cannot check, the safe side, since a saved position is what the bot loads next). **Retention:** a job in the server deletes, every hour, the outbox rows recorded more than 30 days ago that come strictly before the lowest checkpoint and the outbox's last row, in batches of one statement each that computes that bound itself; a reader without a checkpoint holds nothing back and reads from the start of what is retained, while a checkpoint holds back every row past it, however old, and the job warns, naming the consumer, its position and when it last saved, and emits a telemetry event, when a checkpoint keeps rows past the window. **Restore:** after restoring the database from a backup, the Janus admin stops the bot first (a running bot would save its position in memory again), restores, lets the server start (migrations and fold), clears every checkpoint (`bin/server eval "Server.Release.reset_consumer_positions()"`) and starts the bot right after, so it reads from the start: no check in the server can tell every restore apart. No gap between the reset and the start: a reader without a checkpoint holds nothing back, so until the bot's first save a retention run can delete rows older than the window that it was meant to replay. A dump restored into a new Postgres cluster brings transaction IDs that cluster has not reached, so at every start the server folds an outbox holding such IDs into transaction 0, in sequence order, before anything it records, which is what makes the restored outbox readable at all; but the fold reorders the restored history against every position the old database handed out with a transaction ID above 0, so a bot holding such a position would skip the restored rows it had not read yet, which is why the fold also clears every checkpoint, in its own transaction, naming the consumers in its warning. After a fold, a fresh read sees the restored rows in sequence order, which can differ from the order they were first served in across transactions; the rows of one transaction keep their order. The server also answers a `Last-Event-ID` whose transaction ID it has not reached with `400`, after which the bot clears its checkpoint and reads from the start, but that only catches a position still above the new cluster's IDs: once they pass it, it reads as this database's own, and a point-in-time restore of the same cluster rewinds the IDs and keeps the cluster's identity, so its positions cannot be told apart at all. The fold and the `400` are safety nets, not a replacement for the reset. **Rollback:** a server older than the checkpoints serves none and has no reset function, so a bot that loads its checkpoint does not stream against it, by design and logged. Rolling the server back to any such version therefore rolls the bot back first, clients first as the deploy order says, to a version that keeps its position in memory only, which starts with no position and so replays the whole outbox once, as the first deploy of the checkpoints does, duplicates from any handler not idempotent against Discord included. Every server version that read the outbox by sequence is older than the checkpoints, and needs more: while it overlaps the newer one, the newer one appends without the lock it relies on, so a bot reading from it can skip rows for good; the rolled-back bot is therefore stopped before the server's rollback and started after it, so it reads from the start. Rolling forward again deploys the server first; when the rollback went to a version that read the outbox by sequence, the Janus admin then stops the bot, clears every checkpoint on the new server (`bin/server eval "Server.Release.reset_consumer_positions()"`) and starts the new bot right after, which reads from the start; otherwise the new bot keeps its checkpoint and resumes after it, handing on again once what the rolled-back bot handled since. A rolled-back append leaves a gap in the sequence numbers, which is expected, and the stream never waits on one. The stream reads when a committed command wakes it over PubSub (best effort, reaching only connected nodes, and lost to an open stream after a PubSub restart until its client reconnects, and finding nothing new while an older transaction holds the horizon back, when the quick reads described above pick the rows up) and polls every 5 seconds as the durable fallback; a read that fails because the database is away (a connection error) logs a warning and leaves the stream open until the next poll, while a read that fails for any other reason (a missing table or grant) ends the stream with the error in the log, rather than keep a stream open that sends nothing. It sends a keep-alive comment after 15 seconds without a write, however often it is woken, so idle timeouts do not close it and a client that closed its connection is noticed (a peer that vanished silently only once TCP gives up retransmitting). A row whose type has no `DomainEvent` variant is skipped with a warning, never sent, so the stream does not stall on it; after skipped rows the stream sends an `id` with no data, so the client's `Last-Event-ID` moves past them, for good (see Unknown domain event types). When the server shuts down, or the connection's supervisor exits for any other reason, the stream ends at once and the bot reconnects to the new container.
- **Parking:** a stream message on which the bot's stream process itself crashes (a bug in the stream or dispatch code, or a domain event it cannot decode) would crash it again at every restart, since the restart resumes from the checkpoint saved just before it. So the bot reports each crash tied to a stream message, with its position and the crash formatted without arguments, with `POST /api/domain-events/consumers/{consumer}/crashes` (`reportStreamCrash`, the same consumer and position rules as the checkpoint's save), and the server keeps the count, one crash record per consumer in `domain_events.stream_crashes`, since the bot's process loses its memory on a restart. Crashes are counted, not starts at one checkpoint, which a quiet outbox gives at every deploy. Only crashes in a row at one position count: a crash at another position starts over, and a checkpoint saved at or past the record's position clears it, as does clearing the checkpoint. The third crash in a row (`:park_after_crashes`) parks the stream message, in one transaction with saving the consumer's checkpoint at its position and deleting the crash record: the restarted bot resumes after it. The parked record copies the domain event type, envelope ID and the Event it is about from the outbox row at park time, and keeps the error and crash count; parking a position again reopens its record, which keeps its last dismissal (who and why) for the audit trail. Parking logs an error and emits `[:server, :domain_events, :stream_message, :parked]`, the telemetry event to alert on, after the commit. A Janus admin lists, replays or dismisses parked stream messages with `bin/server eval` functions over `Server.DomainEvents.ParkedStreamMessages`, which a later web screen will call too. A replay hands the stream message to the bot again out of the stream's order, moving no checkpoint (resetting the checkpoint to before it would hand on every later stream message again): the server's stream claims each replay asked for its consumer once, in one statement, and sends it as `event: replay`, with no `id`, so no position moves, and data a `ParkedStreamMessageReplay` (the position, the replay number and the envelope), giving back unsent the replays it claimed and could not write once the client has gone, and never sending a row with no `DomainEvent` variant, whose replay is refused; should the database be away as it gives replays back or opens a record again, the stream goes on and warns that those replays stay claimed, for a Janus admin to ask for again; the bot dispatches it whatever envelope IDs it remembers, keeps its position, and reports `handled` or `failed` with `PUT /api/domain-events/consumers/{consumer}/parked/{position}/replay` (`reportParkedStreamMessageReplay`), echoing the replay number: handled closes the record, failed opens it again with the error. Only the replay asked for last takes an outcome: the late outcome of an earlier one gets `409` and changes nothing, so it never settles a newer replay. A replay asked for again while the one sent has no outcome may be handled twice, which the Janus admin is told; parking a record again drops its pending replay, with a warning that tells a replay not sent yet from one the bot may still handle; a replay an older bot received stays without an outcome, so replays wait until the bot runs the version that reads `event: replay`. A dismissal closes the record with the Janus admin's name and a reason, and deletes nothing: the record stays for the audit trail and the outbox row goes by retention. Retention keeps the rows from the lowest open or replaying parked stream message on, and warns when one holds rows past the window; the fold moves parked positions into transaction 0 with their rows, in the statement that moves the rows, so it chooses on the positions the rows had (one record per consumer and sequence at most: the one parked where the row was, then an open or replaying one over a closed one, then the first parked; an open or replaying one left where it was gets a warning telling the Janus admin to dismiss it) and clears every crash record. A restore brings the parked records back as the backup had them, so a Janus admin lists them after the restore. A server older than the parking answers a crash report with `404`: the crash then goes on as before, so rolling the server back past it rolls the bot back first, and reverting its migrations drops every parked record.
- **At-least-once:** the bot may see a domain event twice, so every handler is idempotent; status-card edits already are. A restart no longer replays the outbox: the bot resumes after its checkpoint, which it saves after every stream message, so a crash between a handler's effect and its save hands on again at most the stream message in flight. The bot reads from the start, and so sees stream messages again, only without a checkpoint: after a `400` (it then also clears its checkpoint), after the fold or the Janus admin cleared every checkpoint, or on a first start, which the first deploy of the checkpoints is: the bot before it never saved a position, so that deploy replays the whole outbox once. During a deploy Coolify runs the old and the new bot side by side until the new one turns healthy, so both hand on the same stream messages, as they did before the checkpoints, and both save the one checkpoint `bot`, last write wins: the old bot's saves, its last one on its way out included, can overwrite a newer position the new one saved, and a restart before the new bot's next save then hands on again the stream messages in between. It also keeps the envelope IDs of the last 10,000 domain events it handled, in the stream process's memory only; a reconnect resumes with `Last-Event-ID`, and the server never resends a stream message at or below it, so the remembered IDs matter only when the bot reads from the start or the server resends a stream message for any other reason: the bot then skips a domain event whose envelope ID it handled already (the ID decides, never the position). They are gone after a restart, so handlers stay idempotent on their own. The position moves past every stream message once it is dealt with, a stream message whose handlers failed included, and the saved checkpoint with it. A parked stream message is not handed on again until a Janus admin replays it; a replay comes out of the stream's order, after later stream messages, and may repeat an effect it had before the crash that parked it, so handlers stay idempotent for replays too.
- **Handler failures:** each handler runs in a task of its own with a timeout (15 seconds: drawing an event post takes about eight Discord and server calls, up to about fifteen when another run's post won the record, and Nostrum pauses every request for up to 5 seconds on a 429; the stall timer does not run while handlers do), and a failure (raise, throw, exit, error return, timeout) is logged with the handler, the domain event's type, envelope ID and stream position, and counted by a telemetry event, without stopping the other handlers or the stream. It is not retried by the stream: handlers render current state, so the next domain event about the same thing repairs what a failure missed, while a retry would hold up every stream message behind it. A handler may retry within its own time: drawing an event post, which every handler for an event runs so they converge, runs once more after a short delay when a failure that may pass (the server or Discord away for a moment) stopped it, every step being idempotent. Its run has the handler timeout as its deadline and starts an attempt, the retry above all, only with an attempt's time (5 seconds) left, so a retry runs only when the first attempt failed within 9 seconds: 15 seconds do not cover two attempts slowed by Discord's rate limits, and a kill between creating a post and recording it leaves a post only the next run finds by its marker. Each read of a post's first message also starts only with an attempt's time left, so a run slowed while it looks for the post creates none. Until later handlers touch an event, the organizer's Refresh on the setup card (and a Publish answered that the event is no longer a draft) is what repairs a post the `EventPublished` handler failed to draw: it draws the post before it redraws the card. The setup card is private and ephemeral: if the handler failed for good and the organizer no longer has the card (dismissed, or Discord reloaded), nothing draws the post until a later handler for the event runs, and only the bot's log says so. A crash of the stream process itself, which no handler failure causes, restarts it from its checkpoint, saved just before the stream message it crashed on, so one it cannot get past crashes it again at once. When the crash is tied to a stream message (its decoding, deduplication, dispatch or the checkpoint save after it), the bot reports it, logs an error saying whether the server parked it, emits `[:bot, :domain_event_stream, :crash]` with `parked` in its metadata, and, when the server counted the crash or may count the next one (the report failed with the server unreachable, a timeout, a `5xx`, `408` or `429`), waits 2 seconds before it crashes, and at the third crash in a row the server parks it and the bot moves past it (see Parking). The wait keeps the stream's supervisor, 3 restarts in 5 seconds, from giving up while the server parks, however many bad stream messages come in a row: OTP counts restarts in whole seconds, and restarts 2 whole seconds apart never put 3 within 5 seconds; the delay and the intensity are one invariant, which a test checks. A crash the bot cannot tie to a stream message, or one whose report the server refused for good (the `404` of a server older than the parking, a `422`, any other refused `4xx`) or that raised, which the server would never count, gets no wait and still stops the bot after a few restarts within seconds, rather than leave it up without the server's domain events. A server that keeps failing crash reports with such a passing error (a bug in `reportStreamCrash`, a broken crash record table answering `500`) never counts, so never parks: the bot restarts its stream every few seconds for as long as it lasts, which is intended, since the bot stays up for Discord interactions and the server may count the next report. Its only signal is the bot's: `[:bot, :domain_event_stream, :crash]` repeating with `parked: false` at one position, and the error log at each crash. The bot reconnects after the server's `retry` time, backs off up to 30 seconds while connects fail, and drops a connection that sends nothing, not even a keep-alive, for 45 seconds.
- **Later:** if AsyncAPI or OpenAPI 3.2 streaming gains Elixir generator support, the description can move there without changing payloads.

### Deployment

Coolify, self-hosted on our server, deploys every service from the monorepo as its own Docker image. Each service gets its own Coolify resource, so the bot can later move to a second server that Coolify manages over SSH, with no change to the code.

| Service | Image | Exposed | Notes |
| --- | --- | --- | --- |
| Server | Multi-stage `apps/server/Dockerfile` building the `server` release, with `apps/server` as Coolify's base directory | HTTPS via Coolify's proxy | The image's start command migrates (`bin/server eval "Server.Release.migrate()"`), then starts the server, so migrations run in the new container; Coolify's pre-deploy command stays empty, since it runs in the old one; health check on `/health`; listens on IPv4 only, all it needs since Traefik reaches it over the Docker network's IPv4 (the IPv6 wildcard fails with `eafnosupport` on hosts without IPv6 support); never publishes its port, since a request without `X-Forwarded-Proto` counts as internal and is not redirected to HTTPS (Traefik 2.11.9, 3.1.3 or later; see `apps/server/README.md`); carries the network alias `janus-server`, the stable name the web app calls it by, since Coolify gives its container a new name on every deploy and a consistent container name would turn off rolling updates |
| Bot | Multi-stage `apps/bot/Dockerfile` building the `bot` release, with the repository root as Coolify's base directory, since the bot depends on `packages/client_ex` by path; `apps/bot/Dockerfile.dockerignore` keeps the context to the bot's and the client's build inputs | Nothing: it listens on no port, only connects out to Discord and the server | Config: `SERVER_BASE_URL=http://janus-server:4000`, the server's network alias, so it shares the server's Coolify destination; `SERVER_API_TOKEN`, the bot's own server API token, runtime only; `DISCORD_BOT_TOKEN`, a runtime-only variable; `DISCORD_TEST_GUILD_ID` unset, so `/ping` registers globally; health check is a command inside the container, since there is no port to probe: the bot touches `/tmp/janus-bot-healthy` every 10 seconds while connected to Discord's gateway (a heartbeat sent and acknowledged in the last two heartbeat intervals, on a gateway connection the previous check saw too, since Nostrum's connected state alone, and a heartbeat sent before a close, also cover reconnect loops Discord refuses), and `janus-bot-healthcheck`, a script in the image that both the image's `HEALTHCHECK` and Coolify's command health check run by that one word (Coolify's command field refuses quotes, pipes and `$(...)`), fails once the file is missing or over a minute old; with 15 second probes, 3 retries and a 90 second start period (no start interval, which an older builder refuses), a first boot turns healthy within about 70 seconds, a resume costs one or two failed probes, and the container turns unhealthy within about 55 seconds of a clean close it cannot recover from or a reconnect loop, 96 of a half-open connection, 105 of a hung VM, and 137 of the last heartbeat when a connection hangs after the websocket upgrade (see `apps/bot/README.md`, Health check); unhealthy is a signal only, since neither Docker nor Coolify restarts an unhealthy container; Erlang distribution off; logs its Discord application's settings on READY, so the production application's portal settings (separate application owned by a Developer Team, Public Bot, code grant and privileged intents off, no install link) can be checked from the log; always deployed with force, since Coolify tags this SHA-256 repository's images `:HEAD` (see `apps/bot/README.md`) |
| Web app | Multi-stage `apps/web/Dockerfile` building the SvelteKit `adapter-node` server, with the repository root as Coolify's base directory, since it installs from the root pnpm lockfile; `apps/web/Dockerfile.dockerignore` keeps the context to the workspace manifests, the lockfile, the web app's build inputs and `packages/client_ts` | HTTPS via Coolify's proxy, at `https://janus.driky.lol` | Runs `node build` with production dependencies only; health check on `/health`, which never calls the server, so a server outage does not block web deploys; never publishes its port; `SERVER_BASE_URL` is the server's address on the internal Docker network, `http://janus-server:4000` through the server's network alias, so both resources share one Coolify destination; the server answers it over plain HTTP since the request carries no `X-Forwarded-Proto`; `ORIGIN=https://janus.driky.lol` fixes the origin SvelteKit's CSRF check compares against, instead of deriving it from the `Host` header (see `apps/web/README.md`); `SERVER_API_TOKEN` is the web app's own API token, read when the app starts and used server-side only |
| Postgres | Coolify database resource, `postgres:19` | Internal network only | Scheduled dumps kept on the server, copied off-site (see Backups) |

- **Releases:** CI's `release` job deploys a push to `main` once every check passed: for each service whose paths changed since its last deploy, recorded as a GitHub deployment, it starts a forced deploy through Coolify's API and waits for it to run healthy, server first (see `tools/deploy/README.md`). Each Dockerfile builds only its own app and the generated client it uses. Coolify's own auto deploy stays off on every resource, since it deploys on every push, before CI has passed.
- **Secrets:** Discord token, API tokens, database URL and mail-provider key live in Coolify's environment variables, never in the repo. Each client of the server has its own API token (`BOT_API_TOKEN` and `WEB_API_TOKEN` on the server, `SERVER_API_TOKEN` on the bot and the web app), so one can be rotated or revoked without the other. The Coolify API token CI deploys with (abilities `deploy` and `read`) is the GitHub environment secret `COOLIFY_DEPLOY_TOKEN` of the `production` environment, which only `main` can use.
- **Order:** server first, then bot and web app, so a new API is live before any client uses it. A change that tightens what the server accepts goes the other way: clients first, then the server; the release always deploys the server first, so such a change ships in two pushes to `main`: the clients' change first, then the server's.
- **Platform:** the Coolify dashboard is at `https://coolify.driky.lol`. Coolify's Traefik owns ports 80 and 443 and gets Let's Encrypt certificates through the Cloudflare DNS challenge, which can also issue the wildcard certificate preview hostnames need. How the server itself is set up (proxy, certificates, the other services sharing it) is documented in the `Driky/homelab` repo, not here.

#### Backups

Coolify can only push backups to S3-compatible, SFTP, FTPS or WebDAV storage ([docs](https://coolify.io/docs/databases/backups)), so neither drive is a native target.

- **Google Drive (chosen):** Coolify writes scheduled dumps to `/data/coolify/backups/`; a host cron job runs `rclone sync` from there to a Google Drive folder. rclone's Google Drive backend is stable.
- **Proton Drive (not chosen for now):** rclone's Proton Drive backend has no active maintainer and failing integration tests ([forum](https://forum.rclone.org/t/proton-drive-uploads-failing-with-code-200501-2501-loop-after-re-auth-v1-71-1/53373/2.md)). Proton now ships an official Drive CLI and SDK; revisit once it can run headless on a server.
- **Restore test:** an agent runs weekly. It downloads the newest dump from Google Drive, restores it into a throwaway `postgres:19` container, runs migrations and a smoke query per module schema, and reports pass or fail. A failure, or a dump older than 26 hours, alerts us.

#### Preview deployments

Previews deploy only for pull requests labelled `preview`. Coolify's automatic PR previews stay off; a GitHub Action on the `labeled` event calls Coolify's deploy API with the pull request number (`POST /deploy?uuid=<web app>&pr=<number>`), and later pushes redeploy only while the label is on. Coolify removes the preview when the PR is merged or closed ([docs](https://coolify.io/docs/applications/ci-cd/github/preview-deploy)). A label is used over a title tag because adding or removing it fires a clean event and leaves the title alone.

## Hotspots and open questions

The decisions taken so far are in the Overview table; these are the questions still open, most important first.

| # | Question | Suggested default |
| --- | --- | --- |
| 1 | Merging two persons who are both in the same event: whose vote, RSVP and shares win? | Keep the Discord identity's RSVP and votes, sum the expense shares, record the merge in the audit log |
| 2 | Plus-ones in cost splits: does a participant with two plus-ones pay three shares by default? | Yes, split by head, adjustable per expense |
| 3 | Reassigning a removed person's share: to whom? | Spread evenly over the remaining beneficiaries of that expense |
| 4 | Disputed transfer: who resolves it? | The organizer, with the decision audited |
| 5 | Currency: one per event, or mixed? | One currency per event in v1 |
| 6 | Invite links: expiry, maximum uses, and what a web-only Person can see of other participants | Expire at the event date; web-only Persons see display names only |
| 7 | Private events: every forum post is visible to everyone with access to the channel | Not supported in v1 |
| 8 | Time zones in the web app and in emails | Viewer's browser zone on the web; the event's zone, stated, in emails |
| 9 | Personal data: email addresses of web-only Persons, retention after an event, account deletion | Needs a short policy before launch |

### To verify in a prototype

- [x] Whether Discord posts a visible system line each time the bot makes someone follow a post. It does for the add-member call, and the line cannot be deleted; a mention added to the status card by an edit, then removed, makes the person follow with no trace ([finding](spikes/forum-follow-system-line.md)).
- [x] The exact server count at which Discord reviews the Server Members permission: none since June 10, 2026; review starts at 10,000 unique users who can see the app, with a yearly reapplication ([finding](spikes/server-members-intent-review.md)).
- [x] That the forum can be locked so only the bot creates posts and sets tags while members still reply ([finding](spikes/forum-bot-only-posts.md)).
- [x] Dropdowns and user pickers inside pop-up forms, for the expense form's "shared by" field: [finding](spikes/modal-user-picker.md). A user picker works but offers the whole server, so "shared by" is a dropdown of the event's attendees.
- [x] Rate limits when the status card is edited often during a busy poll: [finding](spikes/status-card-edit-rate.md).

## Suggested build order

Each step is usable on its own, and identity comes first because every later step depends on a person not being a Discord ID.

1. **Foundation:** person and identity model, Discord sign-in, server settings, forum setup with the pinned post.
2. **Events and attendance:** create with a fixed date, publish as a post, status card, Interested, Going, Decline, tags.
3. **Date poll:** dropdown voting in Discord, grid in the web app, organizer pick, auto-accept.
4. **Action list:** `/me`, mentions in the post, daily digest, commitment deadline.
5. **Preparation:** tasks, claiming, info requests.
6. **Expenses:** equal split, balance sheet, audit log.
7. **Settlement:** transfers, mark as sent, optional confirmation, disputes.
8. **Web-only Persons:** invite links, email sign-in, passkeys, email notifications, identity linking and merging.
9. **Refinements:** plus-ones, co-organizers, participant removal and share reassignment, uneven splits, leave-the-post detection, chat-channel notice.

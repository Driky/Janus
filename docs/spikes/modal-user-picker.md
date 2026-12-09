# Spike: dropdowns and user pickers in pop-up forms

**Answer.** Yes, "shared by" can be a user picker. A user select can go in a
Discord pop-up form (modal) when it is wrapped in a Label. It takes
`min_values`, `max_values` (25 at most) and `default_values`, so it can open
with the payer and the other participants already picked. On submit it returns
the picked user IDs, with the resolved users and members. This was observed in
the test guild, along with the other selects (string, role, mentionable,
channel) and the newer radio and checkbox groups.

**Recommendation.** Do not make the user picker the main "shared by" control.
A user select offers every member of the server, and nothing in its payload
can limit it to the event's participants: observed, it even accepts and
returns a pre-filled user who is not a member of the server. It also cannot
offer web-only Persons, who are participants in Janus. Use a **string select
whose options are the event's participants**, all selected by default, with
the person's internal ID as each option's value. It has the same 25 limit as
a user select, so past 25 participants the form drops the list and offers
"everyone going", sending any other split to the web app. Whatever the
control, the bot must check every submitted value against the current
roster.

Observed on 2026-12-05 against the dev application "Janus dev" in the test
guild, in the text channel `#general` and in a forum post, on a device
(desktop or mobile) the human did not report
(see [Limits of this test](#limits-of-this-test)). Documentation read on
2026-12-05.

## What works in a modal today

Read in the [component reference][ref], the [modal guide][modal-guide] and
the [change log][changelog];
"observed" marks what the prototype confirmed.

| Component | Type | In a modal since | Notes |
| --- | --- | --- | --- |
| Label | 18 | Aug 25, 2025 | Top-level wrapper for every interactive modal component: `label` (45 characters at most, observed), optional `description` (100), one `component`. The description "may display above or below the component depending on the platform". |
| Text Input | 4 | Feb 8, 2022 | Inside a Label. The Action Row form is deprecated in modals. |
| String Select | 3 | Aug 25, 2025 | Inside a Label. Up to 25 `options` (observed), `default: true` per option, `required` (defaults to `true`). |
| User Select | 5 | Sep 10, 2025 | Inside a Label (observed: an Action Row is refused). `default_values`, `min_values`, `max_values` up to 25 (observed), `required`. |
| Role Select | 6 | Sep 10, 2025 | Same fields as User Select. |
| Mentionable Select | 7 | Sep 10, 2025 | Users and roles; same fields. |
| Channel Select | 8 | Sep 10, 2025 | Same fields, plus `channel_types`. |
| Text Display | 10 | Sep 10, 2025 | Top-level markdown text; 4000 characters across the modal. |
| File Upload | 19 | Oct 15, 2025 | 0 to 10 files. |
| Radio Group | 21 | Feb 12, 2026 | One choice among 2 to 10 options. |
| Checkbox Group | 22 | Feb 12, 2026 | 1 to 10 options (observed), `min_values`, `max_values`, `default` per option. |
| Checkbox | 23 | Feb 12, 2026 | A single yes or no; cannot be required. |

Limits that matter for the expense form:

- **Five top-level components per modal** ([modal object][modal]). Observed:
  six are refused with `BASE_TYPE_MAX_LENGTH` "Must be 5 or fewer in length".
  Each Label counts as one, so a modal holds at most five fields.
- **25 values per select**, both for `options` and for `max_values`
  (observed: 26 refused with `BASE_TYPE_BAD_LENGTH` and `NUMBER_TYPE_MAX`).
  So a user select cannot pre-fill more than 25 people either.
- **`default_values` must fit between `min_values` and `max_values`** (observed:
  three defaults with `max_values: 2` are refused with
  `COMPONENT_TOO_MANY_DEFAULT_VALUES`).
- **`required: true` (the default) forbids `min_values: 0`** (observed:
  `COMPONENT_REQUIRED_ZERO_MIN_VALUES`). An optional select needs
  `required: false` and `min_values: 0`.
- **No disabled components in a modal** (observed: `MODAL_COMPONENT_DISABLED`).
- **`default_values` are not checked against the server's members.**
  Observed: a user select pre-filled with Discord's system account, which is
  not a member of the test guild, was accepted (204), shown, and submitted
  back with that ID in `values`; `resolved.users` held it and
  `resolved.members` did not.
- **No filter on a user select.** The documented fields are `custom_id`,
  `placeholder`, `default_values`, `min_values`, `max_values`, `required`,
  `disabled`. Its options are "automatically populated based on the server's
  available users" ([user select][user-select]). Nothing restricts it to a
  list of users, to a role, or to the members of a thread.
- **No paging inside a modal.** A modal holds no buttons, so the "paged list"
  pattern the design uses for private cards cannot apply in a form.

## How values come back

Observed in the `MODAL_SUBMIT` interaction (type 5) for the default variant;
the shape matches the [modal submit data][submit] documentation.
Each top-level Label comes back with its `id` and the inner component; inner
components carry `type`, not `component_type` as in message interactions.
Personal fields of the owner are replaced by placeholders here.

```json
{
  "custom_id": "spike-modal:shared-by:attempt1",
  "components": [
    { "type": 18, "id": 1, "component": { "type": 4, "id": 2, "custom_id": "amount", "value": "42.30" } },
    { "type": 18, "id": 3, "component": { "type": 5, "id": 4, "custom_id": "shared_by_users",
        "values": ["OWNER_ID", "1578564390074974320"] } },
    { "type": 18, "id": 5, "component": { "type": 3, "id": 6, "custom_id": "shared_by_list",
        "values": ["discord:OWNER_ID", "discord:1578564390074974320", "guest:sam", "plus-one:OWNER_ID:1"] } },
    { "type": 18, "id": 7, "component": { "type": 22, "id": 8, "custom_id": "shared_by_checkboxes",
        "values": ["discord:OWNER_ID", "discord:1578564390074974320", "guest:sam", "plus-one:OWNER_ID:1"] } },
    { "type": 18, "id": 9, "component": { "type": 5, "id": 10, "custom_id": "paid_by", "values": ["OWNER_ID"] } }
  ],
  "resolved": {
    "users": { "OWNER_ID": { "...": "user object" }, "1578564390074974320": { "bot": true, "...": "user object" } },
    "members": { "OWNER_ID": { "roles": [], "permissions": "...", "...": "partial member" },
                 "1578564390074974320": { "roles": ["..."], "...": "partial member" } }
  }
}
```

- A user select returns snowflakes in `values`, and the modal-level
  `data.resolved` holds a `users` entry and, for guild members, a `members`
  entry for each of them.
- A string select and a checkbox group return the option `value` strings the
  bot chose, so the bot can put its own participant keys there.
- The bot itself could be picked and pre-filled in a user select. Nothing
  stops a bot account from being "shared by".
- A mentionable select returns bare IDs with no type: whether an ID is a user
  or a role is only known from which `resolved` map holds it (observed:
  `users` and `members` for a user, `roles` for a role).
- A role select offered the bot's managed role, and a channel select limited
  to `channel_types` `[0, 11, 15]` returned a forum channel, with the partial
  channel in `resolved.channels` (observed).
- A user select with `required: false` and `min_values: 0`, and a string
  select with 25 options and `max_values: 25`, were both accepted and returned
  what was picked (observed).
- A radio group returns `value` (one string), a text input `value`, and a
  Text Display comes back as `{ "type": 10, "id": 1 }` with no value
  (observed).
- A pre-filled user select that the person leaves alone comes back with the
  defaults in `values`, so the bot cannot tell "kept the defaults" from "picked
  the same people" (observed in the default variant, where every default was
  kept).
- Removing a pre-filled user and searching for one works: in a second run
  the bot was taken out of the user select and the owner, found through
  search as the human reported, was the only value that came back
  (observed, search as reported).
- The modal's own `custom_id` (100 characters at most) is the only state that
  comes back, so it must carry the event ID, as button IDs already do.

## Recommended design for "shared by"

| Option | Verdict | Why |
| --- | --- | --- |
| User select | Not as the main control | Offers the whole Discord server, not the event; no web-only Persons or plus-ones; values are Discord IDs that the anti-corruption layer must map to persons; still capped at 25. |
| String select of participants | **Recommended** | Lists exactly the participants, web-only Persons included; values are the bot's own keys (a `PersonId` is 36 characters, under the 100 allowed); `default: true` on every option pre-fills everyone. Plus-ones need no option of their own: their shares fall on the host's head count, as the domain model says. |
| Checkbox group of participants | Optional, at most 10 participants | Same values as the string select, every name visible without opening a dropdown. Newest component (Feb 2026), so older clients are the risk. |
| Both a user select and a string select | Rejected | Two "shared by" fields would disagree, and each costs one of the five slots. |

The expense form then fits the five slots exactly: amount, what for, shared
by, paid by, and the split method as a radio group (equal, by shares, exact).
Option labels are display names, truncated to 100 characters.

Past 25 participants, the string select cannot list everyone and a user
select cannot pick more than 25 either. The form replaces "shared by" with a
radio group, "everyone going (N)" or "another split", and the reply to
"another split" links to the expense in the web app, which the design already
names as the place for long lists and uneven splits. Splitting the roster
across several selects was rejected: it spends up to four of the five slots
and still stops at 100.

## What the bot must validate on submit

The modal is drawn by the client from the bot's payload and comes back
without any guarantee about the roster. Discord enforces the shape (counts,
required fields), not the meaning, and a modified client could send values
the form never offered (inferred). On every submit the bot checks:

1. The modal `custom_id` names an event that exists, and the submitting user
   may add an expense to it (a participant, an organizer, or a Discord server
   admin), and the event still accepts expenses (not settled or cancelled).
2. Every "shared by" value is a participant of that event **now**, with a
   status eligible for cost splits. The roster may have changed while the
   form was open, and a user select lets anyone pick any server member, the
   bot included.
3. Each user select ID maps to a person through the Discord identity; an ID
   with no person, a bot account, or a person who is not a participant is
   refused, and the reply names who was refused rather than silently dropping
   them.
4. Each string select value parses as one of the bot's own keys; values are
   deduplicated; at least one beneficiary remains.
5. The amount parses as a positive amount in the event's currency, with the
   currency's number of decimals. Discord does not check it: a text input
   returns whatever was typed (observed: `564654`).
6. The submit is recorded once: the interaction ID is the idempotency key of
   the command the bot sends to the server, so a retried HTTP call does not
   record the expense twice.

## Forum post versus text channel

No difference (observed). The default variant was run in a post of the
forum `#spike-modal-forum`: the interaction's `channel` was the post, type 11
(public thread), with the forum as `parent_id`. The same modal opened (204),
and the submit had the same shape and values as in `#general`, with the
`resolved` users and members of the server.

The post's only thread member was the bot (`member_count: 1` in the
interaction's channel object), yet the owner, who was not following it, could
use the form and pick themselves. So a user select in an event post offers
the server's members, not the post's followers, which matches the
documentation ([user select][user-select]) and is one more reason not to treat
it as the roster.

## Evidence

### Prototype

[`modal-user-picker/spike-modal.mjs`](modal-user-picker/spike-modal.mjs), a
Node script with no dependencies:

- `register` creates the guild command `spike-modal` with
  `POST /applications/{app}/guilds/{guild}/commands` (never `PUT`, so `/ping`
  is untouched). It has one optional string option `variant` with the choices
  `shared-by` (the default), `other-selects` and `edge`.
- `listen` opens a gateway session with intents `0` (interactions arrive
  without any intent), with heartbeat, resume and re-identify. On
  `/spike-modal` it first sends nine probe modals, each breaking one
  documented rule, then the real modal, and falls back to a smaller modal if
  Discord refuses it. On submit it logs the full interaction to a file outside
  the repository and answers with an ephemeral echo of the values, marking
  each picked user as a member or not and as a participant or not.
- `delete` removes the `spike-modal` command.

The three variants:

| Variant | Components |
| --- | --- |
| `shared-by` | Amount (text input); shared by as a user select, `min_values: 1`, `max_values: 25`, `default_values` the invoker and the bot; shared by as a string select of a simulated roster (invoker, bot, a web-only Person, a plus-one), all `default: true`; the same roster as a checkbox group; paid by, a single user select pre-filled with the invoker. |
| `other-selects` | Mentionable select (optional, invoker as default); role select (optional); channel select limited to text channels, public threads and forums (optional); user select with `required: false`, `min_values: 0`; string select with 25 options. |
| `edge` | Text display; user select whose `default_values` include the invoker, the bot and Discord's system account (a real user who is not a member of the guild); radio group for the split method; optional text input; required single user select with no default. |

### Observed calls (2026-12-05, UTC)

| Time | Call | Result |
| --- | --- | --- |
| 08:44:40 | `POST /applications/1578564390074974320/guilds/{guild}/commands` | 201, command `1578693582116884622` |
| 08:44:44 | Gateway identify, `intents: 0` | `READY` |
| 08:45:35 | `INTERACTION_CREATE`, type 2, `/spike-modal` in `#general` (channel type 0) | |
| 08:45:35 | Nine probe callbacks `POST /interactions/{id}/{token}/callback`, type 9, sent concurrently | Five answered 429 (`retry_after` 0.3 s, `global: false`) and were retried; all nine ended in 400 with the codes quoted above |
| 08:45:36 | Tenth callback: the `shared-by` modal | 204: a 400 does not use up the interaction, so a bot can retry a refused modal inside the 3 second window |
| 08:46:04 | `INTERACTION_CREATE`, type 5, modal submit | Payload above |
| 08:46:04 | Callback type 4, `flags: 64`, `allowed_mentions: { parse: [] }` | 204 |
| 08:50:47 | `/spike-modal variant:other-selects`; nine probes sent one after the other | All 400 again; the eighth drew one 429 (`retry_after` 0.3 s) after seven calls in 0.6 s |
| 08:50:49 | The `other-selects` modal | 204, 1.6 s after the interaction arrived |
| 08:51:14 | Submit of `other-selects` | Mentionable: the owner; role: the bot's managed role; channel: a forum; optional user select: the bot; 25-option select: three values |
| 08:51:29 | `/spike-modal variant:edge` (probes already done in this process) | Modal 204 at 08:51:29.6 |
| 08:51:40 | Submit of `edge` | User select values: the owner, the bot and the non-member; radio group `equal`; text; single user select: the owner |
| 08:51:51 | `/spike-modal` (default variant) again | Modal 204 |
| 08:52:43 | Submit of the second `shared-by` run | The bot removed from the pre-filled user select: `values` holds only the owner, and `resolved` only the owner; string select and checkbox group kept all four; amount `564654` (the text input does no number check) |
| 08:53:27 | `/spike-modal` in the forum post (channel type 11) | Modal 204 |
| 08:53:31 | Submit in the forum post | Same shape and values as the first run; reply 204 |
| 08:53:51 | `DELETE /applications/1578564390074974320/guilds/{guild}/commands/1578693582116884622` | 204; only `/ping` remains |

Other observations made without the human:

- A callback to a made-up interaction ID answers 404 `Unknown interaction`
  (10062) before the body is checked, so modal shapes cannot be validated
  without a real interaction.
- Callbacks for one interaction are rate limited: concurrent ones drew five
  429s, and even one after the other the eighth call in 0.6 s drew one. The
  prototype now sends its probes one after the other, since every 429 counts
  against the shared token. A real bot sends one callback, so this only
  matters for retries after a 400.
- `GET /guilds/{guild}/members` answers 403 `Missing Access` (50001) without
  the Server Members intent, as documented ([list guild members][list]), but
  `GET /guilds/{guild}/members/search?query=...` answers 200 without it. A
  user select never needs either: the client fills it.

### Probe results

Each probe is a minimal modal breaking one rule; all were refused with HTTP
400 and code 50035 `Invalid Form Body`.

| Probe | Error at | Code |
| --- | --- | --- |
| Six top-level components | `data.components` | `BASE_TYPE_MAX_LENGTH` "Must be 5 or fewer in length." |
| Three `default_values`, `max_values: 2` | `component.default_values` | `COMPONENT_TOO_MANY_DEFAULT_VALUES` |
| `disabled: true` on a user select | `component.disabled` | `MODAL_COMPONENT_DISABLED` |
| User select in an Action Row | `components.0.components.0` | `UNION_TYPE_CHOICES` "Value of field "type" must be one of (4,)." (only a text input may sit in a modal Action Row) |
| String select with 26 options | `component.options` | `BASE_TYPE_BAD_LENGTH` "Must be between 1 and 25 in length." |
| `max_values: 26` | `component.max_values` | `NUMBER_TYPE_MAX` "less than or equal to 25" |
| `required: true` with `min_values: 0` | `component.min_values` | `COMPONENT_REQUIRED_ZERO_MIN_VALUES` |
| Checkbox group with 11 options | `component.options`, `component.max_values` | `BASE_TYPE_BAD_LENGTH` "between 1 and 10"; `NUMBER_TYPE_MAX` "less than or equal to 10" (the default `max_values` is the option count) |
| Label text of 46 characters | `label` | `BASE_TYPE_BAD_LENGTH` "Must be between 1 and 45 in length." |

## Limits of this test

- **One person, two members.** The guild holds the owner and the bot, so the
  user select's behaviour on a large server was not exercised. The
  documentation only says it is "automatically populated based on the
  server's available users"; whether it lists or searches members past a
  certain size is not documented and not observed. Search itself works on
  this small server: the human reported that in the second default run they
  removed a pre-filled user and picked a user through search, and the payload
  of that run holds the searched user only. The payload alone cannot show
  that search was used.
- **Device not reported.** The human did not report whether they used
  desktop or mobile, and the interaction payload does not say. Mobile is not
  verified. The documentation names one platform difference: a Label's
  description "may display above or below the component depending on the
  platform". Checkbox and radio groups are the newest components (February
  2026), so a client older than that is the most likely place for them to
  fail.
- **Pop-up opened from a command.** Janus will open the expense form from a
  button on a private card. The [callback types][callbacks] allow a modal in
  answer to a component interaction, so this is read, not observed.
- **Listener restarts.** The listener was restarted twice between runs (to
  add the forum hint, then to send probes one after the other). No
  interaction arrived during a restart; each run above was answered by a
  running listener.

## Consequence for the design

- "Shared by" in the expense form is a string select of the event's
  participants, everyone selected by default; past 25 participants it becomes
  "everyone going" or the web app.
- Pop-up forms cannot page a list, so the design's "lists longer than 25 are
  paged" applies to private cards only.
- The Discord Integration context maps user select IDs to persons when a user
  select is used elsewhere (for example "assign a task to"), and treats every
  submitted value as untrusted input.

[ref]: https://docs.discord.com/developers/components/reference
[user-select]: https://docs.discord.com/developers/components/reference#user-select
[modal]: https://docs.discord.com/developers/interactions/receiving-and-responding#interaction-response-object-modal
[modal-guide]: https://docs.discord.com/developers/components/using-modal-components
[submit]: https://docs.discord.com/developers/interactions/receiving-and-responding#interaction-object-modal-submit-data-structure
[changelog]: https://docs.discord.com/developers/change-log
[callbacks]: https://docs.discord.com/developers/interactions/receiving-and-responding#interaction-response-object-interaction-callback-type
[list]: https://docs.discord.com/developers/resources/guild#list-guild-members

# apps/bot

The Discord bot: its own Mix project and release, built on [Nostrum](https://hex.pm/packages/nostrum) 0.10.4. It holds no state and reaches the server only over HTTP, through the Elixir client in `packages/client_ex`. See [Stack](../../docs/design.md#stack) and [Bot and server communication](../../docs/design.md#bot-and-server-communication).

So far it connects to Discord, logs that it is ready with the guilds (Discord servers) it is in, and answers two slash commands: `/ping`, which checks that it reaches the server, and `/setup`, with which a server admin picks the forum the bot posts events in (see [Forum setup](#forum-setup)):

- On READY it registers `/ping` and `/setup`, in one call, in the test guild when `DISCORD_TEST_GUILD_ID` is set, where the command shows up at once, and globally otherwise, as in production. It logs where, or why Discord refused. It then logs one line with the settings of its Discord application, so the Developer Portal settings can be checked from the log (see [The application settings line](#the-application-settings-line)).
- While it is connected to Discord's gateway, it keeps a file fresh for the container's health check (see [Health check](#health-check)).
- When a member runs `/ping`, it first answers with a deferred response that only that member sees, which Discord shows as the bot thinking, because the server may take up to the ping's 3 second timeout and Discord drops an interaction that gets no response within 3 seconds. It then pings the server's `/api/ping` through the client, with its API token, and edits the response into `Up: the server answered "pong" to a ping.`, with what the server answered, or `Down: the ping to the server failed.`, the same wording as the web app's home page.
- Every failure gives the same `Down` reply: the server refusing the connection, an error status, no answer within 3 seconds, a body that is not the `PingResponse` the API spec describes, or a request that crashes. The cause goes to the log only, one warning line per cause, such as `Ping to the server at http://localhost:4000 failed: it answered with status 503.` The server refusing the bot's API token gives the same `Down` reply, and its own line: `Ping to the server at http://localhost:4000 failed: the server rejected the bot's API token (401); check SERVER_API_TOKEN.` No log line holds the token.
- Every interaction the bot handles starts, once its response is deferred, by resolving the Person behind the member who acts: the bot sends the member's Discord user ID (a snowflake, as its decimal string) and display name (their Discord global display name, or their username when they set none or one that is only whitespace, which the server would refuse as blank; never a guild nickname) to the server's `POST /api/persons/discord`, which registers a Person on the member's first interaction. In a guild it also sends the Discord server the member acts in and whether they hold admin rights there, which the server's role check turns into their roles there (`server_admin`), returned with the Person; in a DM it sends no server. The bot reads the right again on every interaction and stores none of it: the Administrator permission, which the guild's owner always holds. Nostrum 0.10.4 drops the permissions Discord sends with the interaction's member, so `ActingMember` works them out with `Nostrum.Struct.Guild.Member.guild_permissions/2` from the member's roles, which the interaction carries, and the guild's roles and owner, which it reads from Nostrum's guild cache, kept current by the guilds intent's events, or, when the cache misses the guild, from Discord's REST API, both through `DiscordApi`. When neither gives the guild (the fetch fails, raises, exits, throws or is killed: it runs in a task under `GuildFetchSupervisor`, unlinked from the interaction), or a guild interaction carries no member, the member counts as no server admin, a warning names the guild and the user by ID only, `Could not read the admin rights of Discord user <id> in guild <id>, so they count as no server admin: ...`, and their Person is resolved all the same. Today those interactions are `/ping`, `/setup`, a Ping again click and a click on the Start here post's buttons; every button handler does it right after its answer to Discord, through `Bot.Discord.Infrastructure.ActingPerson.resolve/1`, which returns the acting member it read (or `:error` after a crash), so a handler that gates on admin rights, as `/setup` does, reads them from there instead of a second time. A first-time registration is logged at info with the Person ID only, `Registered Person <id> for the member acting in interaction <id>.`, never the display name; a member whose Person exists adds no info line. Should resolving fail, the server client logs why, the bot logs a warning that the interaction went on without its Person, and a crash is logged as an error; the `/ping` reply, and a Ping again click's, is the same in every case. The resolution and the ping each wait up to 3 seconds, one after the other, so when the server hangs the `Down` reply comes after about 6 seconds. Fetching a guild the cache misses waits up to 2 seconds more before the resolution (`:guild_fetch_timeout_ms`), after which the member counts as no server admin with the warning above, `... fetching it did not answer within 2000 ms.`, so the worst case is about 8 seconds, well within the 15 minutes Discord allows for editing a deferred response. Giving up ends only the wait: the request stays queued in Nostrum's ratelimiter and is still sent to Discord, so a timeout does not lighten the load on that rate limit bucket.
- Once the response is deferred, Discord shows the bot thinking until the response is edited, so the edit always follows: should the ping itself crash, from a bug in the bot, the response is still edited into the `Down` reply, and the crash is logged as an error, `The ping for the /ping interaction ... crashed: ...`, the same way `/setup` logs one (see [Forum setup](#forum-setup)).
- The reply carries a Ping again button. A click on it pings the server again and edits the same private reply into the new answer, with the button again, so it can be clicked again. It works on a reply posted before the bot restarted too (see [Buttons](#buttons)).

## Forum setup

A server admin runs `/setup` and picks a forum in its one option, `forum`. Discord offers only forum channels there (`channel_types: [15]`) and only in servers (`contexts: [0]`), and by default shows the command only to members with Administrator (`default_member_permissions: "8"`). That is a default, not a guarantee: a server admin can give the command to other roles, members or channels under Server Settings > Integrations. So the bot checks the member's admin rights itself, the ones `ActingMember` reads for every interaction (the Administrator permission, the guild's owner included, and none when it cannot read them), and the server checks them again with the role check of its Identity and Access context before it saves (see the server README's `setForumChannel`).

`Bot.Discord.Infrastructure.SetupReply` answers it like `/ping`: a deferred response only the admin sees, the acting Person through `ActingPerson.resolve/1`, which returns the acting member it read, so the member and their admin rights are read once per interaction, then the setup for that member, then the response edited into a short plain reply. Should that step crash, there is no member, and the reply is the crash reply. The setup (`Bot.Discord.Application.SetUpForum`):

1. refuses a member who is no server admin, replying that only server admins can run `/setup`, touching neither the forum nor the server;
2. refuses a channel that is not a forum (type 15), as Discord resolved it in the interaction, touching nothing;
3. reads the forum (`GET /channels/{id}`, decoded as it is, since Nostrum's channel struct drops the flags; a flags, overwrites or tags field Discord leaves out counts as none) and the bot's own user ID (Nostrum's cache of the READY user, which it lacks for a moment after a reconnect: the reply then says the bot is still connecting and to try again in a minute, and nothing is touched);
4. works out the lock (`Bot.Discord.Domain.ForumLock`, the settings of [the spike](../../docs/spikes/forum-bot-only-posts.md)), refusing, before any write, a forum whose own tags leave no room for the bot's within Discord's 20;
5. writes the bot's member overwrite, allowing View Channel, Send Messages, Embed Links, Manage Threads and Send Messages in Threads and no longer denying them, every other bit kept; then the `@everyone` overwrite, denying Send Messages and no longer allowing it, every other bit kept. Each is its own `PUT /channels/{id}/permissions/{overwrite id}`, so the forum's other overwrites stay. The bot's comes first, so a failure in between never leaves the bot unable to post;
6. locks the tags and adds the Require tag flag (16) to the forum's flags. The tags are the forum's own, with their IDs and emojis, then whichever of `Gauging interest`, `Picking a date`, `Scheduled`, `Settling up`, `Done`, `Cancelled` and `Start here` it lacks, every one moderated, an admin's own included. A forum's tag named like one of the bot's, whatever its case and the whitespace around it (an admin's `done `), counts as it: it takes the bot's spelling, keeping its ID and emoji, so posts keep it and later code finds it by the bot's name, and no second one is added. Only one tag takes a name: when a tag already has the bot's exact spelling, or an earlier tag took it, a tag named like it keeps its own name, since two tags of one name could be refused. Discord refuses to turn on Require tag while every tag is moderated (400, code 40066), so on a forum that requires no tag yet this takes three writes: a `PATCH` of the tags with `Start here` still unmoderated, a `PATCH` of the flags, then the forum read again for the IDs Discord gave the new tags and a `PATCH` of the tags with every one moderated (sent without their IDs, the new tags would be created again). In between, the `@everyone` deny keeps most members from posting, but a member whose role overwrite allows Send Messages (see below) can post tagged `Start here`, and that window stays open if the last `PATCH` is refused, until `/setup` runs again. Should the forum read again hold tags someone added meanwhile, so the bot's no longer fit, the setup stops there, and the reply says the forum is partly locked and to delete some tags and run `/setup` again. On a forum that already requires a tag, as on a rerun, one `PATCH` of the tags, every one moderated, does it, and the flags are left alone: Discord keeps the flag then;
7. and only then asks the server to save the forum as the Discord server's forum channel (`PUT /api/discord-servers/{id}/forum-channel`), sending the member who ran `/setup`, with the Discord server they act in and their admin rights there, as `POST /api/persons/discord` takes them.
8. and, once the server saved it, and only then, since a forum it did not save is not the server's forum, posts and pins the Start here post there (`Bot.Discord.Application.PostStartHere`, through the `Bot.Discord.Application.ForumPosts` port that `Bot.Discord.Infrastructure.ForumThreads` implements, with the rules in `Bot.Discord.Domain.StartHere`). The server never hears of the post, so the bot finds it again in Discord each time: a post the bot owns that carries the Start here tag. It reads the forum again for the Start here tag's ID, lists the forum's open posts (`GET /guilds/{id}/threads/active`, keeping those of the forum) and its closed ones (`GET /channels/{id}/threads/archived/public`, every page of 100, which takes Read Message History: without it Discord answers Missing Access, 50001, as measured), both decoded as they are, since Nostrum's channel struct drops a thread's flags and tags. A post closed between the two listings is in both and counts once, as the closed listing, read last, shows it: closed, so it is reopened and pinned again. A page whose last post has no archive timestamp, which Discord marks optional, ends the closed listing there, with a warning in the log, since asking without one would get the newest page again without end. It keeps the pinned one of the bot's posts, else the oldest (the smallest snowflake, compared as a number), and deletes the others (`DELETE /channels/{id}`), so a rerun leaves one. Two setups of one forum at the same moment can each create a post, since each lists the forum before the other creates; the one that pins second is refused (30047), its reply says another post got pinned meanwhile, and the next `/setup` deletes the extra one. It reopens the post kept if it is closed or locked (`PATCH` with `archived` and `locked` false), retitles it only when its title changed, since Discord allows two renames of a channel in 10 minutes and Nostrum would wait out the limit, and edits its first message, which has the post's ID, to the current text and buttons, or, should a moderator have deleted that message (10008, Unknown Message, on every edit), deletes the post and creates a new one; or, with none, creates it (`POST /channels/{id}/threads`) with the Start here tag, which the locked forum requires (40067 without one). Then it unpins any other pinned post (`PATCH` of its `flags` without PINNED, `2`, its other flags kept), since a forum pins one post and Discord refuses a second (30047), and pins its own unless it already is. A post the bot does not own is never deleted, only unpinned.

A refused step stops the setup there and nothing is saved; the forum may be left partly locked, and running `/setup` again redoes every step and leaves what is in place as it is. The reply names the forum as `<#id>` and says it is locked, or says what went wrong in words an admin can act on, each step its own: only server admins can run `/setup`; not a forum; too many tags; too many tags once someone added some during the setup, the forum partly locked; the bot still connecting; a missing View Channel (to read the forum); Manage Roles and the five forum permissions (the overwrites, see below); Manage Channels (the tags and flag); or a forum locked but not saved, because the server could not be reached, did not answer in time, failed on its side with a 5xx, as during a deploy, or limited the bot's rate with a 429 (run `/setup` again), because it refused the bot's API token (ask whoever runs the bot to check `SERVER_API_TOKEN`), because its role check does not count the member as a server admin there (403: ask a server admin to run `/setup`; the server answers the same to an API token other than the bot's, which the log tells apart), or because it refused the request or answered it unexpectedly (ask whoever runs the bot, whose log says why); or a forum locked and saved whose Start here post could not be posted or pinned, naming what to grant where Discord said a permission is missing (View Channel; Read Message History to list closed posts; Send Messages to create the post; Manage Threads to pin, unpin, reopen or delete posts), or that another post got pinned while it set up (Discord's 30047, as when two setups of one forum run at the same moment), or that someone renamed or deleted the Start here tag, which a rerun puts back, and saying running `/setup` again is safe and finishes it; or an error in the bot. The reply to a setup that went through links the pinned post as `<#id>`. A failed setup is logged as a warning with its whole outcome, Discord's error included, and a crash as an error, without the arguments of its stack frames, of a call it exited from, or the value of a non-atom exit reason or of a throw, which it names by type only, or an error's message, which can carry runtime terms, so an error shows only its exception's module, such as `** (MatchError)`; once deferred, the response is always edited.

What the lock leaves as it is:

- **An admin's overwrites keep every bit.** Discord lets a bot allow or deny, in an overwrite, only permissions it holds in the server. So an existing `@everyone` or bot overwrite on the forum that allows or denies a permission the bot lacks, such as Attach Files, may make Discord refuse the write with Missing Permissions (50013). The reply for a refused overwrite names both causes: the bot lacking Manage Roles or one of the five forum permissions, or such an overwrite, which an admin must remove. This is untested: only a person can write such an overwrite, so it could not be reproduced.
- **Role overwrites that allow Send Messages stay.** A role allowed Send Messages on the forum (a common "Members" setup) beats the `@everyone` deny, so the first lock does not hold for its members. Post creation stays blocked by the second lock (a tag required on every post, every tag moderated), so the forum is still locked, but those members keep the rights of a post's creator on their older posts: they can rename and archive them.
- **The forum picked before stays locked.** Running `/setup` with a different forum saves the new one, but nothing unlocks the old one: its `@everyone` deny, moderated tags and Require tag flag stay until an admin removes them by hand, and so does its Start here post, whose buttons keep working since they carry no event ID. Two setups of one server at once, on different forums, lock both, and the server keeps the one saved last.

### Permissions

The invite link asks for `292326296592` (`mix discord.setup` prints it, and so does the production link below):

| Permission | Bit | Why |
| --- | --- | --- |
| View Channel, Send Messages, Embed Links, Manage Threads, Send Messages in Threads | `292057795584` | What the bot does in the forum: create posts with a tag, change their tags, reply, embed, pin and close. It gives them to itself in its member overwrite on the forum, which Discord allows only for permissions it holds in the server |
| Manage Channels | `16` | Editing the forum's tags and flags |
| Manage Roles | `268435456` | Writing the forum's permission overwrites (Manage Permissions on a channel) |
| Read Message History | `65536` | Listing the forum's closed posts, to find the Start here post when it is closed. The bot does not give it to itself on the forum, as it does the five above: Discord lets a bot give, in an overwrite, only what it holds, so a role without it would make `/setup` fail. Without it, the reply to `/setup` says to grant it |

A bot already in a server with an older link needs these: give its role these permissions, or invite it again with the new link.

## Layers

The bot is the Discord Integration bounded context, `Bot.Discord`, split like every context of the server into three layers checked at compile time by [boundary](https://hex.pm/packages/boundary):

| Layer | Module | May use |
| --- | --- | --- |
| Domain | `Bot.Discord.Domain` | Nothing outside itself and Elixir's standard library |
| Application | `Bot.Discord.Application` | Domain |
| Infrastructure | `Bot.Discord.Infrastructure` | Domain, Application and libraries such as Nostrum |

Put a module under the layer it belongs to: the Nostrum consumer is `Bot.Discord.Infrastructure.Consumer`, the ping reply `Bot.Discord.Domain.ServerPing`, a button's ID `Bot.Discord.Domain.ButtonId`, the button router and handlers `Bot.Discord.Infrastructure.ButtonRouter` and `Bot.Discord.Infrastructure.PingButton`, the `/ping` use case `Bot.Discord.Application.PingServer`, the use case that resolves the acting Person `Bot.Discord.Application.ResolveActingPerson`, the acting member as plain data `Bot.Discord.Domain.DiscordMember` (with the Discord server they act in and whether they hold admin rights there, as a boolean), its translation from Nostrum's interaction `Bot.Discord.Infrastructure.ActingMember` and the step that runs the resolution `Bot.Discord.Infrastructure.ActingPerson`, the server port they call `Bot.Discord.Application.Server`, and the port's implementation over the client `Bot.Discord.Infrastructure.ServerClient`. For `/setup`: the lock's rules `Bot.Discord.Domain.ForumLock`, over the forum as plain data (`Forum`, `PermissionOverwrite`, `ForumTag`), and its replies `Bot.Discord.Domain.ForumSetup`; the use case `Bot.Discord.Application.SetUpForum` and the forums port it locks through, `Bot.Discord.Application.Forums`; the port's implementation over Discord's REST API `Bot.Discord.Infrastructure.ForumChannels`, the translation of the command `Bot.Discord.Infrastructure.SetupCommand`, and its handler `Bot.Discord.Infrastructure.SetupReply`. A layer exports the modules the layers above it use (`exports` in its `use Boundary`). A call the table does not allow fails `mix compile`, and so `mix test`. `Bot.Application` is the composition root and may call `Bot.Discord` and what it exports. It also names the context's processes to supervise, such as the consumer, without the context exporting them: boundary checks calls, not module names used as values (its `aliases` check is off), so this compiles, and only the composition root may do it. Domain and Application are strict, so they reach no library outside Elixir's standard library (`Logger` counts as one); to allow one, list it in that layer's `deps` and in `Bot.Discord`'s.

Developer tools that the bot never runs live in `dev/`, which compiles in dev and test only, outside `Bot.Discord`: `mix discord.setup` is the boundary `Bot.DiscordSetup`, which uses no other part of the bot.

## Buttons

Discord keeps a message's buttons for as long as the message exists, and on a click hands the bot back only the clicked button's custom ID. The bot holds no state, so the custom ID alone decides what a click does: a button posted before a restart works the same after it.

- **Format:** `<action>` for a button not tied to an event, such as the pinned post's, and `<action>:<event_id>` for an event's button, for example `interested:0193f1a2-7b3c-7def-8123-456789abcdef`. The action is lowercase snake case (`a` to `z`, digits and `_`, starting with a letter) of at most 63 characters, so that with the colon and the 36 characters of the event ID a custom ID stays within Discord's limit of 100. The event ID is the server's UUID, lowercase and hyphenated. `Bot.Discord.Domain.ButtonId` builds, encodes and decodes them, and refuses anything else; it never makes an atom from a custom ID.
- **Routing:** the consumer hands every button click (a message component interaction, type 3, on a button, component type 2) to `Bot.Discord.Infrastructure.ButtonRouter`. It ignores every other message component, such as a select menu, until one has a use. It decodes the custom ID and looks its action up in its route table, a map in its source from each action to its handler module and to whether its buttons are tied to an event (`:event`, with an event ID) or not (`:no_event`, without one), such as `"ping" => {PingButton, :no_event}`, and calls that handler, a `Bot.Discord.Infrastructure.ButtonHandler`, with the interaction and the decoded button ID, so an event's button handler gets the event ID from the click. The handler answers the click itself: should it crash, the router logs the crash as an error, `The handler of the button interaction ... (action ping) crashed: ...`, without the arguments its stack frames carry, and answers nothing more, since the handler may have answered before it crashed and Discord takes one answer.
- **Unknown buttons:** Discord shows "This interaction failed" for a click that gets no answer within 3 seconds, so a click whose custom ID is malformed, whose action has no route, or whose event ID disagrees with its action's route (an event ID on an action tied to no event, or none on an event's action) is answered privately with `This button no longer works.`, and logged as one warning that names the interaction and at most the first 100 characters of the custom ID, such as `The button interaction 1300000000000000002 cannot be routed, so it is answered that the button no longer works: custom ID "rsvp" (unknown_action).` The reason in parentheses is one of `malformed`, `invalid_action`, `invalid_event_id`, `unknown_action`, `unexpected_event_id` and `missing_event_id`. An answer Discord refuses, or whose call raises, exits or throws, is logged as an error.
- **Start here:** the pinned post's New event (`new_event`) and My to-do list (`my_to_do_list`) buttons, not tied to an event, both routed to `Bot.Discord.Infrastructure.StartHereButtons` until the stories that draft an event and open the to-do list replace that handler, keeping the actions. Until then a click is answered privately (interaction response type 4, flag 64) that creating an event, or the to-do list, is not ready yet and is coming in a next version of Janus, rather than that the button no longer works, and then resolves the acting Person. An answer Discord refuses is logged as an error, `Could not answer the New event interaction ...`. The post renders them as primary buttons in one action row.
- **Ping again:** on the `/ping` reply, with the custom ID `ping` (`Bot.Discord.Infrastructure.PingButton`). Its click is acknowledged with a deferred update (interaction response type 6), so it updates the reply it sits on rather than posting a new one, then answered the way `/ping` is, through `Bot.Discord.Infrastructure.PingReply`: the same `Up` or `Down` reply, the same edit after a crash, and the same log lines, naming the `Ping again interaction` instead of the `/ping interaction`.

**Old buttons keep working.** An action, once a button carrying it has been posted, is never renamed, removed or given another meaning, since messages already posted keep the old custom ID. A changed behaviour gets a new action name, and the old action keeps a handler. The one exception is retiring an action on purpose: taking it out of the route table, so that its buttons get the "no longer works" reply. To add a button, add an action, its handler and its tie to an event to the route table. Tests pin the custom IDs of the Ping again button and of the Start here post's buttons, so a change that would break the buttons already posted fails it.

## Event stream

The server publishes its domain events on `GET /api/domain-events`, a stream of server-sent events (see the server's [Event stream](../server/README.md#event-stream)), and the bot reads it, so that Discord can follow the server's state. `Bot.Discord.Infrastructure.DomainEventStream` holds the connection, with the same `SERVER_BASE_URL` and `SERVER_API_TOKEN` as the server client, `Accept: text/event-stream`, and the ID of the last message it dealt with (the stream position, an opaque token the bot sends back as it got it, never parsing it) as `Last-Event-ID` when it has one. The generated client has no function for this endpoint: `Bot.Discord.Infrastructure.ServerSentEvents` parses the stream (any chunking, every SSE line end, comments, `id`, `data`, `retry`) and `Janus.Client.DomainEvents.decode/1` decodes each message's data. `Bot.Application` starts the stream with the other Discord processes, so not in tests.

- **Handlers:** each event goes to every module listed in `:domain_event_handlers` in `config/config.exs`, each a `Bot.Discord.Infrastructure.DomainEventHandler` that gets the client's struct of the event (such as `Janus.Client.RosterChanged`). The list is empty for now: the first handlers come with the status cards. Events are handled one after the other, in the order of the stream; an event's handlers run at once, each in a task of its own under `DomainEventHandlerSupervisor`.
- **Handler failures:** a handler that raises, throws, exits, returns anything but `:ok`, or runs past its timeout (5 seconds) fails alone: the other handlers still get the event and the stream goes on. Each failure is logged as an error naming the handler, the event's type, its envelope ID and stream position, `The domain event handler Bot.StatusCards failed on RosterChanged 0193... (position 7421-3): it did not finish within 5000 ms`, and emits the `:telemetry` event `[:bot, :domain_events, :handler, :failure]`, with the metadata `handler`, `event_type`, `event_id` and `position`. A failed handler is not retried and the event counts as handled: handlers render current state, so the next event about the same thing repairs what a failure missed.
- **Position and resume:** the position moves once a message is dealt with: after an event's handlers ran, whatever their outcome, and after a message the bot skips (an `id` with no data, which the server sends after rows it skipped for good; an event of a type the client does not know yet, since the server deploys first; data that is not a `DomainEvent` envelope). Every reconnect resumes after it, and the bot waits for nothing in between.
- **In memory only:** the bot holds no state of its own, so the position lives in the stream process and nothing is written to disk. A restart of the bot sends no `Last-Event-ID`, and the server replays the whole outbox from the start: every handler must be idempotent on its own.
- **Deduplication:** the stream remembers the envelope IDs of the last 10,000 events it handled and does not hand one of them on again (logged at debug), while its SSE event ID still moves the position. The envelope ID decides, as the design prescribes, never the position: the server sends only the events past `Last-Event-ID`, in order, so a filter on the position would skip nothing it sends, while the IDs catch an event read again while the bot still remembers it, as when it reads from the start after a `400`. The set is empty after a restart, and an event delivered again after its ID was forgotten is handled again.
- **Restoring the database:** after restoring the server's database from a backup, restart the bot. A restarted bot reads from the start of the outbox, which is always safe; a bot that only reconnects keeps a position that may point past events the restored outbox holds, or sort after them, and would skip those for good. The server's own restore handling is a safety net, not a replacement for the restart: it folds an outbox restored into a new Postgres cluster into transaction 0, which reorders the restored history against the positions the old database handed out, and answers a `Last-Event-ID` whose transaction ID it has not reached with `400` (the bot then reads from the start), but transaction IDs of another cluster, or of an earlier point in time of the same one, cannot always be told from its own. Restart the bot too after rolling the server back to a version that read the outbox by sequence.
- **Backpressure:** the connection hands the stream one chunk of the body at a time and reads the next only once the stream handled the events in it, so a replay of the whole outbox to slow handlers waits in the server and TCP's flow control, not in the bot's memory.
- **Supervision:** `DomainEventStreamSupervisor` runs `DomainEventHandlerSupervisor` and then the stream, `rest_for_one`, so a stream that keeps crashing is restarted there before it counts against the bot's top supervisor. It still stops the bot if it crashes within moments of every start, after four rounds of three restarts within 5 seconds, rather than leave the bot up without the server's events. A stream that crashes only after a long replay (on an event deep in the outbox) never reaches those counts: it keeps restarting and replaying the outbox to the idempotent handlers, and each crash is logged.
- **Reconnecting:** when the stream ends (the server ends it on every deploy) or breaks, the bot reconnects after the server's `retry` time (3 seconds). A connection that never proves healthy (the server unreachable, an error status, or a `200` that ends before it delivers a message or a comment) doubles the delay for each such failure in a row, up to 30 seconds. A connection proves healthy, and starts the delay over, once it delivers a message or a keep-alive comment: the server sends its `retry` with its `200`, before it first reads the outbox, so a server whose reads fail for good (a missing table) and end every stream right after the `200` is backed off from too. Every delay is at least 1 second (`min_delay`) and at most 30 seconds, whatever `retry` the server sends. When nothing at all, not even the server's keep-alive comment, arrives for 45 seconds, the bot drops the connection and reconnects. A connection that sends more than 1 MiB (`max_pending_bytes`) without ending a line or a message is dropped with a warning, rather than cut an event short, and counts as a failed connect. Req retries nothing itself and has no receive timeout: the stream owns both.

The settings are in `config/config.exs` under `:domain_event_stream`: `retry`, `min_delay`, `max_backoff`, `stall_timeout`, `handler_timeout` (in milliseconds), `recent_event_ids` (how many envelope IDs to remember) and `max_pending_bytes` (how much of a line or message not yet ended the bot holds). The log lines to expect, none of which holds the API token:

```
[info] Connected to the domain event stream at http://janus-server:4000, reading from the start of the outbox.
[info] The server ended the domain event stream at http://janus-server:4000.
[info] Reconnecting to the domain event stream at http://janus-server:4000 in 3000 ms.
[info] Connected to the domain event stream at http://janus-server:4000, resuming after position 7421-3.
[info] Skipped the domain event 0193... (position 7421-4) of type EventRescheduled, which this bot does not know yet.
[warning] Skipped the message at position 7422-1 of the domain event stream: its data is not a DomainEvent envelope: ...
[warning] The domain event stream at http://janus-server:4000 failed before the stream began (connection refused).
[warning] The domain event stream at http://janus-server:4000 failed: the server answered with status 503.
[warning] The domain event stream at http://janus-server:4000 broke while streaming: ...
[warning] The domain event stream at http://janus-server:4000 sent nothing for 45000 ms, so the bot dropped the connection.
[warning] The domain event stream at http://janus-server:4000 sent more than 1048576 bytes without ending a message, so the bot dropped the connection.
[error] The server rejected the bot's API token (401) on the domain event stream at http://janus-server:4000; check SERVER_API_TOKEN.
[error] The server at http://janus-server:4000 answered 406 to the domain event stream: it does not serve text/event-stream there; check that SERVER_BASE_URL is the Janus server.
[error] The server at http://janus-server:4000 answered the domain event stream with text/html; charset=utf-8, not text/event-stream; check that SERVER_BASE_URL is the Janus server.
[error] The server at http://janus-server:4000 answered 400 to the domain event stream: it refused the Last-Event-ID the bot sent (7421-3), so the bot reads from the start of the outbox on its next connect.
[error] The domain event stream request to janus-server:4000 crashed: invalid scheme "janus-server" for url: janus-server:4000/api/domain-events; check that SERVER_BASE_URL starts with http:// or https://.
```

A `200` whose content type is not `text/event-stream` (as from another service at `SERVER_BASE_URL`) fails the connection, as the SSE spec has it: its body is not read, and it counts as a failed connect. After a `401`, a `406` or such a `200` the bot keeps trying with the backoff, so a fixed configuration recovers without a restart. After a `400` it also keeps trying, but without its position: the server refused that `Last-Event-ID` (malformed, or a position of another database after a restore), and would refuse it again, so the next connect reads from the start of the outbox, and the remembered envelope IDs skip the events the bot handled recently.

## Configuration

Settings come from environment variables, read in `config/runtime.exs`. Never commit them. `mix discord.setup` writes the two Discord ones to `apps/bot/.env`, which git ignores (see [Create a bot and a test guild](#create-a-bot-and-a-test-guild)).

| Variable | Required | Meaning |
| --- | --- | --- |
| `DISCORD_BOT_TOKEN` | Yes | The bot's token, from the Bot tab of the application in the Discord Developer Portal |
| `DISCORD_TEST_GUILD_ID` | No | The ID of the guild (Discord server) you test the bot in. When set, the bot logs whether it reached that guild and registers its commands there |
| `SERVER_BASE_URL` | In production | The server's base URL, an absolute http or https URL such as `http://server:4000`; the same variable as the web app's. In development it defaults to `http://localhost:4000`, where `mix phx.server` listens |
| `SERVER_API_TOKEN` | In production | The bot's API token, which it sends the server as `Authorization: Bearer <token>`: the server's `BOT_API_TOKEN`. At least 32 visible ASCII characters (no spaces, control characters or newlines); generate one with `openssl rand -hex 32`. In development it defaults to `dev-only-bot-api-token-not-for-production`, the development server's default for `BOT_API_TOKEN` |

Without `DISCORD_BOT_TOKEN`, or outside development without `SERVER_BASE_URL` or `SERVER_API_TOKEN`, the bot refuses to start and says which variable is missing. It also refuses a `SERVER_API_TOKEN` shorter than 32 characters or with a character outside visible ASCII, in development too, and outside development either client's development default (`dev-only-bot-api-token-not-for-production` or `dev-only-web-api-token-not-for-production`), which the server refuses in production, and never prints the value. It also refuses a `SERVER_BASE_URL` that is not an absolute http or https URL with a host, that has a port outside 1 to 65535, or that holds user information (`user:password@`), a query (`?...`) or a fragment (`#...`): user information would end up in every failed ping's log line, and the client appends the API's paths to the base URL.

Which modules the consumer reaches Discord's REST API and the server through is wired in `config/config.exs` (`:discord_api` and `:server`): Nostrum calls the consumer without arguments, in a new process for each event, so they cannot be passed to it. The tests wire Mox mocks there instead. Tests need none of these variables: Nostrum does not start in the test environment, so tests use no Discord token and no network, and `config/config.exs` sets a fixed `server_api_token` for them.

## Create a bot and a test guild

Do these steps once, in the browser and the Discord app. `mix discord.setup` then stores the token and the test guild for you.

Development needs a Discord application of its own, separate from the production one, with its own token. The bot overwrites the commands it registers on every start: a development run would otherwise replace production's commands, or leave its own behind for production's users.

1. In the [Discord Developer Portal](https://discord.com/developers/applications), select New Application, give it a name (for example `Janus dev`) and create it.
2. On the application's Installation page, set Install Link to None and save. Discord does not let a bot be private while its application has an install link.
3. On the Bot page, turn Public Bot off and save, so that only you can add the bot to a server.
4. On the same page, leave the three Privileged Gateway Intents (Presence, Server Members, Message Content) off. The bot uses only the guilds intent (see `config/config.exs`), which is not privileged.
5. Still on the Bot page, select Reset Token, confirm, and copy the token. Discord shows it only once: if you lose it, reset it again. Never paste it into a chat, an issue or a commit.
6. In the Discord app, create a server to test in: the + button at the bottom of the server list, then Create My Own. A server of your own keeps the bot's tests away from other people.

Then, from `apps/bot`:

```bash
mix discord.setup
```

Paste the token at the prompt. Nothing shows while you paste or type, not even stars. The task then:

1. checks the token with Discord and names the bot. If Discord rejects the token, it says so and writes nothing;
2. lists the servers the bot is in. A new bot is in none, so it prints a link that adds the bot to a server: open it, pick your test server, select Authorize, then press Enter in the terminal. It then proposes that server as the test guild. If the bot is in several servers, it numbers them and you pick one. You can skip the test guild, which is optional;
3. writes `DISCORD_BOT_TOKEN` and `DISCORD_TEST_GUILD_ID` to `apps/bot/.env`, which git ignores and only you can read (mode 0600), and prints the commands to run the bot. It refuses to write the file if git does not ignore it, and keeps any other line already in it.

The task can also read the token from a password manager's command line: pipe the command that prints the token into `mix discord.setup`, and it reads the token from standard input instead of asking.

Run it again whenever you like, for example after resetting the token: it offers to keep the token already in `.env`, which it checks with Discord again, or to replace it, and it proposes the test guild already there.

`mix discord.setup` is a developer tool. It lives in `dev/`, which compiles in dev and test only, so the release holds none of it and `MIX_ENV=prod mix discord.setup` finds no such task. It sends its requests through the proxy that `HTTPS_PROXY` names, if any.

## Run

From `apps/bot`, load `.env` into your shell. This exports its variables to the shell, and to the programs you start from it, until you close it:

```bash
set -a; . ./.env; set +a
```

Then start the bot:

```bash
mix run --no-halt
```

Once connected, the bot logs lines like these:

```
[info] Discord bot ready as Janus#4821. Guilds: 1100000000000000001. Test guild 1100000000000000001 is among them.
[info] Connected to test guild Janus test (1100000000000000001).
```

If the test guild is not among the bot's guilds, the first line is a warning that asks you to invite the bot to it. A wrong token stops Nostrum at start-up with `Authentication rejected, invalid token`. The bot then registers its commands and logs `Registered the /ping and /setup commands in test guild 1100000000000000001.`, followed by its application's settings, for a development application owned by your own account:

```
[info] Discord application 1200000000000000001 (Janus dev): public bot off, requires code grant off, privileged intents none (flags 0), owned by a user, not a team, install link none.
```

### Try /ping

1. Start the server on `http://localhost:4000` (see [Server](../../README.md#server), step 11 of the root README).
2. In the terminal where you loaded `.env`, start the bot as above. In development it pings `http://localhost:4000`; to ping a server elsewhere, set `SERVER_BASE_URL` first, for example `export SERVER_BASE_URL=http://localhost:4123`, and, unless that server runs in development with its default tokens, set `SERVER_API_TOKEN` to that server's `BOT_API_TOKEN` too.
3. In your test guild, type `/ping` and pick the bot's command. Only you see the answer: `Up: the server answered "pong" to a ping.`, with a Ping again button under it. Select it: the same reply is updated with a new answer.
4. Stop the server and run `/ping` again: the answer is `Down: the ping to the server failed.`, and the bot's log says why, for example `Ping to the server at http://localhost:4000 failed: the server is unreachable (connection refused).`

Without `DISCORD_TEST_GUILD_ID` the command is registered globally instead, which Discord can take a while to show in every guild.

The bot registers its commands in one place per run and never removes those it registered in the other. After a run without `DISCORD_TEST_GUILD_ID`, the global `/ping` stays registered, so once you set a test guild again, `/ping` shows up twice there: the guild command and the global one, which both reach the same bot. The bot has no way to clear it, so remove it by hand, with the token from `.env`: send `PUT https://discord.com/api/v10/applications/<application id>/commands`, where the application ID is on the General Information page of the application in the Developer Portal, with the body `[]` and the header `Authorization: Bot <token>`, for example with curl. Discord can take a while to drop it from the guild.

## Test

```bash
mix test
```

The tests feed the consumer the event structs Nostrum would deliver, and replace Discord's REST API and Nostrum's guild cache, behind `Bot.Discord.Infrastructure.DiscordApi`, with a [Mox](https://hex.pm/packages/mox) mock, so Discord is mocked at the Nostrum boundary. The health file process reads the gateway sessions through `Bot.Discord.Infrastructure.GatewaySessions`, which the tests mock too, and writes the file in each test's temporary directory; `NostrumGatewaySessions`, the thin part that walks Nostrum's processes, is tested against a stand-in for Nostrum's shard tree (a `DynamicSupervisor` registered as `Nostrum.Shard.Supervisor`, with `Nostrum.Shard` children holding a `:gen_statem` session), which pins the shape it relies on when Nostrum is upgraded. The server client's tests, and the tests that run `/ping`, and a Ping again click built from its custom ID alone, through the consumer, the use case and the real client (one of them checks that the bot sends its API token), ping a local HTTP server started by [Bypass](https://hex.pm/packages/bypass) that answers like the server's `/api/ping` and `POST /api/persons/discord` (one of them checks that the bot resolves the member's Person, with their ID, display name, the Discord server they act in with their admin rights there, and the API token, before it pings). The event stream's tests run `DomainEventStream` against a Bypass server that answers like `GET /api/domain-events`, with Mox mocks of `DomainEventHandler` as handlers, and against a bare TCP server for a connection that breaks or stalls. Property tests written with StreamData run with them.

## Deployment

Coolify builds the bot's image from [`Dockerfile`](Dockerfile), with the repository root as the build context: the bot depends on the generated client in `packages/client_ex` by path (`../../packages/client_ex`), so the image keeps the repository's layout under `/app` and builds from `/app/apps/bot`. [`Dockerfile.dockerignore`](Dockerfile.dockerignore) keeps the context to the bot's `mix.exs`, `mix.lock`, `config/` and `lib/`, and the client's `mix.exs` and `lib/`: about 70 kB of sources, where the whole checkout with its fetched dependencies and builds is over 450 MB. The client's `mix.lock` stays out, since the bot's `mix.lock` pins the client's dependencies too, and so do its tests, its `generator/` and the bot's `.env`. BuildKit reads that file because it sits next to the Dockerfile under the Dockerfile's name, so it applies to this image only.

The build needs BuildKit, Docker's default builder and the one Coolify uses, for the context file and the `RUN --mount` build secret. The CI `bot` job builds the image the same way on every push, so a build input missing from the allowlist fails there before it fails in Coolify, then checks that the release refuses to start without a Discord token (see [Continuous integration](../../README.md#continuous-integration)).

- **Builder:** the server's: `erlang:29.0.6-slim`, pinned by tag and digest, with Elixir 1.20.3 installed from its official release for OTP 29 and checked against the release's published SHA-256, and Hex 2.7.0 and rebar3 3.28.0 as in CI. It fetches the production dependencies, the client's included, with `mix deps.get --only prod --check-locked`, which fails when `mix.lock` is out of date, compiles them without the client (`mix deps.compile --skip-local-deps`), then the client and the bot with `mix compile`, and builds the default release, `bot`. `mix.exs` needs no `releases` entry for it.
- **Runner:** the server's `debian:trixie-*-slim`, pinned by tag and digest: Debian 13, the release the Erlang image is built on, so the ERTS shipped in the release finds the same libraries. It adds those libraries and CA certificates, which the server client verifies an `https` `SERVER_BASE_URL` against; Nostrum verifies Discord with the CA list of the `certifi` package inside the release. It adds no `curl`: the health check script runs `sh` and `find`, which every Debian image has. It runs the release as the unprivileged `bot` user from `/app`. The release belongs to root, so the `bot` user can read it but not change it: a compromised bot process cannot persist by rewriting its own code or config, which stays as built until the next deploy. The release's runtime writes go to `/tmp` instead (`RELEASE_TMP`, `ERL_CRASH_DUMP` and the health file). It turns Erlang distribution off (`RELEASE_DISTRIBUTION=none`, as for the [server](../server/README.md#distribution)), so nothing listens: no epmd, no distribution port. It declares no port, since the bot only connects out, to Discord and to the server. Its start command, `sh -c "rm -f /tmp/janus-bot-healthy; exec bin/bot start"`, first removes a health file left by the run before, which after a crash restart would otherwise pass the health check until the bot starts, then execs the release, which execs the BEAM: the BEAM runs as PID 1 and gets `docker stop`'s SIGTERM, and the bot stops in well under a second.
- **Behind a TLS-intercepting proxy:** the download steps take an optional build secret, `ca_bundle`, mounted over the system CA bundle for that step only. Coolify passes none. Pass a full CA bundle with `--secret id=ca_bundle,src=<path>` when your network re-signs TLS.

The release reads its configuration when it starts (`config/runtime.exs`), so none of it is baked into the image. In production:

| Variable | Value |
| --- | --- |
| `SERVER_BASE_URL` | `http://janus-server:4000`: the server's network alias on the Docker network the resources share, as for the web app. The server answers it over plain HTTP, since the request carries no `X-Forwarded-Proto` (see the server's [Deployment](../server/README.md#deployment)) |
| `DISCORD_BOT_TOKEN` | The production application's token (see [The production Discord application](#the-production-discord-application)). Runtime only: Coolify must not make it available at build time, where it would be handed to `docker build` |
| `SERVER_API_TOKEN` | The bot's API token, the same value as the server's `BOT_API_TOKEN` (see [Configuration](#configuration)). Runtime only, like the Discord token |
| `DISCORD_TEST_GUILD_ID` | Not set. Without it the bot registers `/ping` and `/setup` globally, in every guild it is in; with it, production would register them in that one guild only |

Without `DISCORD_BOT_TOKEN`, `SERVER_BASE_URL` or a valid `SERVER_API_TOKEN`, the release exits at once with a message naming the variable (see [Configuration](#configuration)).

### Health check

The bot listens on no port, so Coolify cannot ask it over HTTP whether it is up, and a port opened only for that would be one more thing listening. Instead the check is a command run inside the container, on a file the bot keeps fresh:

- `Bot.Discord.Infrastructure.HealthFile`, started with the consumer, checks every 10 seconds whether the bot is connected to Discord's gateway (`Bot.Discord.Infrastructure.GatewayHealth`): whether a Nostrum shard session is in its connected state, sent a heartbeat no more than two heartbeat intervals ago, had that heartbeat acknowledged, and is on the same gateway connection as at the previous check. When the bot is connected, it touches `/tmp/janus-bot-healthy`; when it is not, it removes the file. It also removes a file left by an earlier run when it starts, and the image's start command removes it before the release starts. The path and the interval are set in `config/config.exs` (`:health_file`).
- Why a heartbeat, and not only the connected state: Nostrum enters its connected state on the websocket upgrade, before Discord's HELLO, IDENTIFY and READY, and counts the upgrade as an acknowledgement. It also reconnects on every close code, an invalid token's 4004 included, so a bot whose token was reset loops on reconnects that look connected. A heartbeat sent and then acknowledged shows that Discord kept the connection. Discord asks for a heartbeat about every 41 seconds; Nostrum sends one every interval and reconnects when the previous one went unacknowledged.
- Why the same connection: the upgrade's acknowledgement also covers a heartbeat sent on a connection Discord then closed. A bot that loses its token while connected resumes at once, without Nostrum's 5.5 second wait between identifies, and Discord closes each connection with 4004 within a second, so now and then a heartbeat goes out before a close and keeps counting for up to two intervals. Every reconnect opens a new connection (gun's, `WSState.conn`), and `HealthFile` remembers each shard's connection from one check to the next, so a connection counts only from the second check that sees it: one that lives less than 10 seconds never counts.
- The trade-offs: Nostrum sends its first heartbeat after a random delay of up to one interval after HELLO, and a connection counts from the second check that sees it, so a new bot's file appears up to about 51 seconds after HELLO: the heartbeat comes up to 41 seconds after it, and the first check after the heartbeat counts it, since the check before already saw the connection. A resume costs the file one or two checks: the first check that sees the new connection removes it, and the next one counts the connection on the last heartbeat of the one before it, until its own first heartbeat. So a resume leaves the file missing for 10 to 20 seconds, one or two failed probes, where Docker needs three in a row; a third is possible only when a slow session read or a heartbeat waiting for its acknowledgement falls in the same window. A heartbeat waiting for its acknowledgement, one round trip, counts as not connected: a check rarely falls in that window, and when it does the file is missing for 10 seconds, one failed probe at most. A failed read of the sessions keeps the connections seen before it, so a session that is on the same connection after it still counts.
- The check is `janus-bot-healthcheck`, a script the image installs in `/usr/local/bin` from [`docker/janus-bot-healthcheck`](docker/janus-bot-healthcheck). It succeeds only when the file exists and was modified less than a minute ago (`find /tmp/janus-bot-healthy -mmin -1`). The image's `HEALTHCHECK` and Coolify's command health check both run it by this one word, since Coolify's command field refuses quotes, pipes, `&&`, `;` and `$(...)`.
- How fast it fails. Once the file is missing, the next probe fails within 15 seconds, and Docker marks the container unhealthy at the third failure in a row, 30 seconds after the first: 30 to 45 seconds after the file goes. When the file goes:
  - A clean close the bot cannot recover from, such as Discord out of reach: at the next check, within 10 seconds, so unhealthy within about 55 seconds.
  - A connection that dies silently (half open): the next heartbeat, within one interval, goes unacknowledged, and the check after it removes the file, within about 51 seconds, so unhealthy within about 96 seconds.
  - A loop of reconnects Discord closes, as with a token reset while the bot runs: each pass is a new connection that lives under a second, so no check sees the same one twice and the file goes at the next check, within 10 seconds, so unhealthy within about 55 seconds. A cold start with a bad token never gets there: Nostrum stops the bot at start-up.
  - A connection that stays open without Discord accepting it, such as one that hangs after the websocket upgrade, before HELLO: Nostrum sets no timer there, and the upgrade counts as an acknowledgement, so the connection counts until the last heartbeat, sent on an earlier connection, is two intervals old. The file goes within about 92 seconds of that heartbeat, so unhealthy within about 137 seconds.
  - The bot stops refreshing the file at all, for example a hung VM: the probe fails once the file is a minute old, 60 to 75 seconds after the last touch, so unhealthy within about 105 seconds.
  - The check says whether the gateway connection works, not whether the token is valid: a token reset that Discord does not enforce on the open connection goes unnoticed until it closes.
- Timings, in the image's `HEALTHCHECK`: every 15 seconds, a 5 second timeout, 3 retries, and a 90 second start period, during which only a success counts; Docker probes every 15 seconds during it too. A healthy first boot turns healthy within about 70 seconds at worst (the VM starts and Nostrum connects, a few seconds; the first heartbeat comes up to about 41 seconds after HELLO; the HealthFile check that counts it up to 20 seconds after the connection opens or 10 after the heartbeat; then the next probe up to 15 seconds later), usually well under a minute; the rest of the start period is margin, for a slow start or Discord's connection queue. A start that runs past it still turns healthy, without turning unhealthy first, if the file appears before the third probe after it, about 30 seconds later. There is no `--start-interval`: an older builder refuses it and fails the build, and Coolify's command health check replaces the image's timings with its own (see [Coolify settings](#coolify-settings)).
- A failure to write or remove the file is logged as a warning, and the bot keeps answering Discord: only the health check fails. So is a failure to read the shard sessions, which counts as not connected; the same failure on check after check, such as a session waiting in Nostrum's connection queue, is logged once, and again only after a successful read or for another reason.
- Unhealthy is a signal only. Neither Docker nor Coolify restarts an unhealthy container (Coolify restarts only containers that exited), so the health check gates deploys and shows in Coolify's status, and a bot stuck disconnected stays down until someone acts.

`docker inspect -f '{{.State.Health.Status}}' <container>` shows the result of the image's own `HEALTHCHECK`; Coolify runs the same script as its health check (see [Coolify settings](#coolify-settings)).

### The application settings line

On READY, after registering `/ping`, the bot asks Discord for its own application (`GET /applications/@me`) and logs one line with only the facts that show the Developer Portal settings: never the answer itself, which holds more, and never the token. For the production application it must read:

```
[info] Discord application <application id> (Janus): public bot off, requires code grant off, privileged intents none (flags <n>), owned by team <team id> (<team name>), install link none.
```

- `public bot`: the Bot page's Public Bot switch (`bot_public`).
- `requires code grant`: the Bot page's Requires OAuth2 Code Grant switch (`bot_require_code_grant`).
- `privileged intents`: the Bot page's Privileged Gateway Intents switches, read from the application's `flags`: `GATEWAY_PRESENCE`, `GATEWAY_GUILD_MEMBERS` and `GATEWAY_MESSAGE_CONTENT`, or their `_LIMITED` forms for a bot that is not verified, by Discord's names, or `none`. The raw flags follow in parentheses. Discord sets other flags too, on its own terms, so they can be non-zero while no intent is on, for example `APPLICATION_COMMAND_BADGE` (8388608). Registering a command does not set it at once: a development run with `/ping` registered logged `flags 0`.
- `owned by`: `team <id> (<name>)` for an application owned by a Developer Team, or `a user, not a team`.
- `install link`: the Installation page's Install Link setting. `custom URL` when `custom_install_url` is set. `Discord provided (...)` when default install settings are set, naming where: `install_params`, `guild install` (`oauth2_install_params` of the guild installation context, `"0"` in `integration_types_config`) or `user install` (the same for the user context, `"1"`), for example `Discord provided (install_params, guild install)`. `none` only when none of these is set; a null value counts as not set, and so does a value that is not an object where one is expected, such as a list for `integration_types_config`. Only where the settings are is logged, never what they hold.

When Discord refuses the request, the line is a warning with the reason, `Could not fetch the Discord application's settings: ...`; when the answer lacks one of these facts, a warning that says so. Neither stops the bot, and `/ping` is registered first either way.

### Run the image locally

From the repository root:

1. Build the image. Its build context is the repository root:

   ```bash
   docker build -f apps/bot/Dockerfile -t janus-bot .
   ```

2. Start it with your development application's token and test guild from `apps/bot/.env` (see [Run](#run)), on the compose network where the server's image runs as `janus-server` (see the server's [Run the image locally](../server/README.md#run-the-image-locally)), with the server's `BOT_API_TOKEN` from that shell as the bot's `SERVER_API_TOKEN`. `-e NAME` without a value passes the variable from your shell, so no token appears on the command line:

   ```bash
   set -a; . apps/bot/.env; set +a
   export SERVER_API_TOKEN="$BOT_API_TOKEN"
   docker run -d --name janus-bot --network janus_default -e DISCORD_BOT_TOKEN -e DISCORD_TEST_GUILD_ID -e SERVER_API_TOKEN -e SERVER_BASE_URL=http://janus-server:4000 janus-bot
   ```

3. Check the log for the ready, registration and application settings lines, and the health check, which turns `healthy` within about 70 seconds of the start, usually well under a minute, once the bot's first heartbeat is acknowledged on a connection two checks have seen (see [Health check](#health-check)):

   ```bash
   docker logs janus-bot
   docker inspect -f '{{.State.Health.Status}}' janus-bot
   ```

   Run `/ping` in your test guild: it answers `Up` while the server's image runs.

4. Clean up:

   ```bash
   docker rm -f janus-bot
   ```

### Coolify settings

Checked on Coolify 4.7.10.

| Setting | Value |
| --- | --- |
| Build pack | Dockerfile |
| Base directory | `/` |
| Dockerfile location | `/apps/bot/Dockerfile` |
| Domains | None: the bot serves nothing. Coolify accepts an application without a domain |
| Ports exposes | Empty: Coolify accepts an application without one |
| Port mappings | None |
| Destination | The server's: `janus-server` resolves only on its Docker network |
| Health check | Type Command, command `janus-bot-healthcheck`, interval 15 seconds, timeout 5 seconds, 3 retries, start period 90 seconds: the image's `HEALTHCHECK` (see [Health check](#health-check)). The command must stay one word: Coolify refuses quotes, pipes, `&&`, `;` and `$(...)` in it |
| Environment variables | `SERVER_BASE_URL=http://janus-server:4000`; `DISCORD_BOT_TOKEN` and `SERVER_API_TOKEN` with Build Variable unchecked, so runtime only: with Coolify's setting that injects build arguments into the Dockerfile on, a build variable is added to the Dockerfile as a build argument, and the image's history shows the values of build arguments its steps ran with; `DISCORD_TEST_GUILD_ID` absent |
| Auto deploy | Off: Coolify's own auto deploy builds every push, before CI has passed (see [Deployment](../../docs/design.md#deployment)) |
| Deploy | Always with force (without cache): this repository uses SHA-256 object IDs, so Coolify tags every image `:HEAD` instead of the commit, and a deploy without force can reuse the image of an earlier commit |

**Rolling updates:** Coolify starts the new container and stops the old one once the new one is healthy, so for up to about 70 seconds during a deploy, until the new bot turns healthy, two bots run with the same token. Discord delivers each interaction to both, both try to acknowledge it, and the second acknowledgement fails and is logged as `Could not acknowledge the /ping interaction ...`; the member still gets one answer. That is acceptable for now.

### The production Discord application

Production has a Discord application of its own, separate from every developer's: the bot overwrites the commands it registers on every start, and each application has its own token. A Developer Team owns it, so it does not depend on one person's account.

1. In the [Discord Developer Portal](https://discord.com/developers/applications), open Teams, create a team and invite the people who manage the bot.
2. Create the application with New Application, choosing the team as its owner, and name it `Janus`.
3. On the Installation page, set Install Link to None and save. Discord does not let a bot be private while its application has an install link.
4. On the Bot page, turn Public Bot off, leave Requires OAuth2 Code Grant off, leave the three Privileged Gateway Intents (Presence, Server Members, Message Content) off, and save. The bot uses only the guilds intent, which is not privileged.
5. Still on the Bot page, select Reset Token and paste the token straight into the `DISCORD_BOT_TOKEN` variable of the bot's Coolify resource, as a runtime-only variable. Do not keep it anywhere else; to replace it, reset it again.
6. Add the bot to the server with this link, where `<application id>` is on the application's General Information page. It asks for the `bot` and `applications.commands` scopes and the permissions the bot needs, `292326296592` (see [Permissions](#permissions)):

   ```
   https://discord.com/oauth2/authorize?client_id=<application id>&scope=bot+applications.commands&permissions=292326296592
   ```

7. Deploy, then check the log: `Discord bot ready as Janus#...` with the server among its guilds, `Registered the /ping and /setup commands globally.`, and [the application settings line](#the-application-settings-line) as above. A global command can take a while to show up in every guild. Then run `/ping` in the server: it answers `Up: the server answered "pong" to a ping.`

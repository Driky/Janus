import Config

# The gateway intents and the token are the bot's own options since
# Nostrum 0.11 (see Bot.Discord.Infrastructure.NostrumBot).
config :nostrum,
  # The bot does not use voice, so Nostrum need not look for its executables.
  ffmpeg: nil,
  youtubedl: nil,
  streamlink: nil

config :bot, connect_to_discord: config_env() != :test

# Every line logged while an interaction is handled carries its ID
# (`interaction_id=...`), and so does the line that says how it ended (see
# Bot.Discord.Infrastructure.InteractionLog), so a member's "nothing
# happened" can be traced. The format is Elixir's default.
config :logger, :default_formatter, metadata: [:interaction_id]

# The IANA time zone database DateTime reads, in every environment and in
# the release: the bot writes an event's time in the event's own zone.
config :elixir, :time_zone_database, Tz.TimeZoneDatabase

# The file that says the bot is connected to Discord's gateway, which the
# container's health check reads (see "Health check" in the README), and how
# often it is refreshed, in milliseconds. It lives in /tmp because the
# release in the image belongs to root and the bot's user cannot write
# there. The health check counts a file older than 60 seconds as stale, so
# the interval stays well under that.
config :bot, :health_file,
  path: "/tmp/janus-bot-healthy",
  interval: :timer.seconds(10)

# How long, in milliseconds, ActingMember waits for Discord's REST API to
# answer when it fetches a guild its cache does not hold, before the member
# counts as no Discord server admin. Nostrum queues the call behind
# Discord's rate limits with no time limit of its own. The tests wait less,
# to stay fast.
config :bot,
  guild_fetch_timeout_ms: if(config_env() == :test, do: 200, else: :timer.seconds(2))

# The server's domain event stream (see "Domain event stream" in the
# README), in milliseconds unless said otherwise:
# - retry: the reconnect delay until the server sends its own (it sends
#   3000);
# - min_delay: the shortest reconnect delay, whatever the server's retry
#   says, so a retry of 0 cannot make the bot reconnect in a tight loop;
# - max_backoff: the cap on that delay, doubled after each failed connect
#   in a row;
# - stall_timeout: how long a connection may send nothing at all before the
#   bot drops it and reconnects; the server sends a keep-alive after 15
#   seconds without a write, so three of them;
# - handler_timeout: how long each handler may run on one domain event:
#   drawing an event's forum post takes about eight Discord and server
#   calls (up to about fifteen when another run's post won the record), the
#   forum's listing to look for the post and to sweep included, and Nostrum
#   pauses every request for up to 5 seconds on a 429, so 15 seconds; the
#   stall timer does not run while handlers do (see the stream's
#   handle_info of a chunk);
# - recent_event_ids: how many envelope IDs of handled domain events the
#   bot remembers, to skip a domain event delivered again;
# - recent_event_versions: for how many Events the bot remembers the last
#   Event version it dispatched, to tell a domain event that comes late;
# - max_pending_bytes: how much of a line or message not yet ended the
#   bot holds, in bytes, before it drops the connection; a domain event's
#   envelope carries IDs and plain facts, far below 1 MiB;
# - consumer: the name the server keeps the stream's checkpoint under,
#   which must be the bot's API client name, so fixed here;
# - checkpoints: where the checkpoint is kept, the server;
# - checkpoint_retry: how long after a failed save of the checkpoint the
#   bot saves its position again, should no message have saved a newer one;
# - parked_stream_messages: where a crash of the stream on a stream message
#   is reported, and a replay's outcome, the server;
# - frozen_events: where an Event is frozen once a critical handler failed
#   on a domain event about it, and its later stream messages held back,
#   the server;
# - crash_restart_delay: how long the stream waits after such a crash
#   before it crashes for good and its supervisor restarts it, so the
#   supervisor never gives up while the server parks stream messages; it
#   goes with DomainEventStreamSupervisor's restart intensity (see there).
config :bot, :domain_event_stream,
  consumer: "bot",
  checkpoints: Bot.Discord.Infrastructure.ServerClient,
  checkpoint_retry: :timer.seconds(5),
  parked_stream_messages: Bot.Discord.Infrastructure.ServerClient,
  frozen_events: Bot.Discord.Infrastructure.ServerClient,
  crash_restart_delay: :timer.seconds(2),
  retry: :timer.seconds(3),
  min_delay: :timer.seconds(1),
  max_backoff: :timer.seconds(30),
  stall_timeout: :timer.seconds(45),
  handler_timeout: :timer.seconds(15),
  recent_event_ids: 10_000,
  recent_event_versions: 10_000,
  max_pending_bytes: 1_048_576

# The ports and timing of the runs that draw an event's forum post
# (Bot.Discord.Infrastructure.EventPosts): the forums and forum posts
# ports they draw it through, the ports of the messages some post in it
# (post_messages) or send its organizers (direct_messages), and, for the
# one retry of a run a failure that may pass stopped (the server or Discord
# away for a moment), after retry_delay milliseconds. A run must be over
# by the stream's handler_timeout, which kills a handler that runs past
# it, maybe between creating a post and recording it: an attempt starts
# only with attempt_time milliseconds left, so the retry only when the
# first attempt failed within handler_timeout - retry_delay - attempt_time
# (9 seconds). An attempt is about eight Discord and server calls (up to
# about fifteen when another run's post won the record), the forum's
# listing to look for the post and to sweep included, plus a read of the
# first message of each of the bot's posts titled as the event and
# created since it, normally none: well within 5 seconds unless Discord
# limits the bot's rate, when Nostrum waits each call out for up to 5
# seconds. Each of those reads also starts only with attempt_time left,
# so a slowed run stops looking before it would create a post it has no
# time to record. An attempt can still be killed, and the next run for
# the event (or a Refresh) finds the post it left by its marker, or
# deletes a duplicate. The tests use the mocks of test/test_helper.exs,
# retry at once and give an attempt no time.
if config_env() == :test do
  config :bot, :event_post,
    forums: Bot.ForumsMock,
    forum_posts: Bot.ForumPostsMock,
    post_messages: Bot.PostMessagesMock,
    direct_messages: Bot.DirectMessagesMock,
    retry_delay: 0,
    attempt_time: 0
else
  config :bot, :event_post,
    forums: Bot.Discord.Infrastructure.ForumChannels,
    forum_posts: Bot.Discord.Infrastructure.ForumThreads,
    post_messages: Bot.Discord.Infrastructure.ForumThreads,
    direct_messages: Bot.Discord.Infrastructure.DirectMessageChannels,
    retry_delay: :timer.seconds(1),
    attempt_time: :timer.seconds(5)
end

# How long the Set date, Reschedule and Open date poll buttons wait for
# what prefills their form (Bot.Discord.Infrastructure.DatePrefill): the
# event, the server's defaults and, for Open date poll, the event's date
# poll, read at once and sharing this one wait: longer than any read's own
# timeout, which the server client gives up at, and short enough that the
# form, the click's first answer, goes out within Discord's 3 seconds. The
# waiting itself is Task.yield_many/2, which a test replaces with
# :yield_many to see the reads share one wait.
config :bot, :date_prefill, read_wait: :timer.seconds(2)

# How long the claim of a one-time effect, such as a confirm request,
# holds it, once the server answered first or resumed (see
# Bot.Discord.Application.OneTimeEffect): another run, such as the one of
# a second bot of an overlapping deploy, is answered held until then. It
# outlasts the run, which handler_timeout
# ends, by 10 seconds, for its last Discord requests to land (Nostrum
# holds a request for up to 5 seconds on a 429), and stays under the 30
# seconds after which the server first retries a frozen Event, so the
# retry of a run that failed finds the lease over and resumes the effect.
config :bot, :event_post, one_time_effect_lease: :timer.seconds(25)

# How often the bot edits a status card (Bot.Discord.Infrastructure.
# StatusCardEdits), as the rate-limit spike found safe
# (docs/spikes/status-card-edit-rate.md): Discord lets each forum post
# take a burst of 5 edits, then 1 per second, and Nostrum answers a 429 by
# pausing every request of the bot, interaction replies included, for up
# to 5 seconds. So a card is redrawn at once after a quiet spell, then at
# most once every window (milliseconds), half the refill rate, which
# leaves room for a second bot process during a deploy. A redraw updates
# the card alone (Bot.Discord.Application.UpdateStatusCard): one Discord
# request, the card's edit, two more when Discord closed the post for
# quiet (reopened on the refused edit, then edited again), and the whole
# post drawn for an event with no post recorded, six requests when it
# creates it (the forum listed twice, two requests each, the forum read
# and the post created). The redraws share a budget of
# requests_per_second Discord requests in any second, 40 percent of
# Discord's global 50: interaction replies are not bound to the global
# limit, so the other 30 serve mentions, digests and the bot's other
# writes. A redraw starts only with room for one request, which it is
# charged as it starts, and the requests it made beyond it are charged as
# it ends, so a second may briefly exceed the budget by the extra
# requests of the redraws in flight. When the budget is short, the
# Discord servers with a card due take turns, the oldest change first
# within each. A redraw reports its event's Discord server, which the
# edits keep for discord_server_retention after the card last changed,
# so a card busy again within the hour is placed at once; an event's
# Discord server is dropped the next time the edits handle a mark, a
# wake they set or the end of a redraw once the hour passed with no
# change to its card, so an idle bot keeps the last ones until its next
# activity. A card whose Discord server is not known waits in a lane of
# its own, which takes one turn. 20 requests a second keep about 40
# constantly busy cards at full speed, one redraw every window each;
# beyond that each card is redrawn about every (busy cards / 20) seconds,
# always with the latest state.
config :bot, :status_card_edits,
  window: :timer.seconds(2),
  requests_per_second: 20,
  discord_server_retention: :timer.hours(1)

# The handlers each domain event the server streams goes to, each a
# Bot.Discord.Infrastructure.DomainEventHandler that leaves alone the
# domain events it does not handle: an EventPublished draws the event's
# forum post; an InterestDeclared or an AttendanceConfirmed makes the
# Person who declared interest or confirmed Going follow it, mentioning
# them in the status card's text and editing the mention away; a
# RosterChanged, a ParticipationDeclined, an AvailabilitySubmitted or an
# AvailabilityChanged marks its status card changed in the status card
# edits (see :status_card_edits above), which redraw the card with the
# counts and the tally the server gives then, collapsing the changes of a
# window into one edit; an EventCancelled draws the event's whole
# post, which says it is off, then closes and locks it; a PlaceSet marks
# the status card changed as a RosterChanged does, so it shows the place;
# an EventArchived draws the event's whole post, which says it took place,
# with the Done tag, then closes and locks it; an EventScheduled draws the
# event's whole post, now Scheduled, then asks everyone Interested to
# confirm, in a reply in it, once it claimed that confirm request on the
# server (see :one_time_effect_lease under :event_post above); a
# ParticipantWithdrew posts a notice in the post that mentions the
# organizers; and an EventRescheduled draws the event's whole post, with
# its new date, then asks everyone Interested to confirm again, as an
# EventScheduled does, those whose Going the reschedule cleared included.
# ParticipationDeclined has one because a decline by a Person who had no
# participation records no RosterChanged, yet changes the Declined count.
# The AttendanceConfirmed handler only follows: the RosterChanged recorded
# after it has the card redrawn, so such a click costs at most one redraw;
# a Person Going was Interested first, but may have left the post since,
# and the design wants Going to follow too. Every draw of an event's post
# draws it again (Bot.Discord.Application.DrawEventPost), and every redraw
# of its card edits it again (Bot.Discord.Application.UpdateStatusCard),
# so they converge. A handler with a one-time effect that later handlers
# depend on, such as a direct message, a mention or a confirm request, or
# one whose effect no later domain event of the Event would repair, says
# it is critical with critical?/0 (see
# Bot.Discord.Infrastructure.DomainEventHandler), and its failure then
# freezes the Event. The EventPublished, EventCancelled and EventArchived
# handlers are critical: skipping any loses the post's drawing for good in
# practice, since a RosterChanged needs a click on the post, a cancelled
# Event gets almost no later domain event, and the archiving is an Event's
# last. The InterestDeclared and AttendanceConfirmed handlers are critical
# too: following is a one-time effect no redraw repeats, and the post's
# later messages reach the Person only if they follow it. So is the
# EventScheduled handler: its confirm request is a mention of everyone
# Interested, a one-time effect, and its drawing gives the post the
# Scheduled tag, which no later domain event redraws. So is the
# EventRescheduled handler: its request to confirm again is a mention, and
# when nobody was Going no RosterChanged follows it, so no later domain
# event would draw the new date. The ParticipantWithdrew handler is
# critical as well: its notice to the organizers is a one-time message no
# later domain event repeats. The DatePollOpened handler is critical too:
# its drawing gives the post the Picking a date tag, which no later
# domain event redraws. So is the DatePollClosed handler: the event then
# waits for its organizers, so no later domain event is sure to stop its
# card asking for votes, and its notice to them, once the deadline closed
# the poll, is a one-time direct message. So is the DatePollBumpDue
# handler, which mentions in the post those on the roster who have not
# voted: a mention is a one-time effect. The RosterChanged,
# ParticipationDeclined, PlaceSet, AvailabilitySubmitted and
# AvailabilityChanged handlers are not: the next change, a Refresh or a
# cancel redraws the counts, the place and the tally, so their failure is
# logged and moved past.
config :bot,
  domain_event_handlers: [
    Bot.Discord.Infrastructure.EventPublishedHandler,
    Bot.Discord.Infrastructure.InterestDeclaredHandler,
    Bot.Discord.Infrastructure.AttendanceConfirmedHandler,
    Bot.Discord.Infrastructure.RosterChangedHandler,
    Bot.Discord.Infrastructure.ParticipationDeclinedHandler,
    Bot.Discord.Infrastructure.EventCancelledHandler,
    Bot.Discord.Infrastructure.PlaceSetHandler,
    Bot.Discord.Infrastructure.EventArchivedHandler,
    Bot.Discord.Infrastructure.EventScheduledHandler,
    Bot.Discord.Infrastructure.ParticipantWithdrewHandler,
    Bot.Discord.Infrastructure.EventRescheduledHandler,
    Bot.Discord.Infrastructure.DatePollOpenedHandler,
    Bot.Discord.Infrastructure.DatePollClosedHandler,
    Bot.Discord.Infrastructure.DatePollBumpDueHandler,
    Bot.Discord.Infrastructure.AvailabilitySubmittedHandler,
    Bot.Discord.Infrastructure.AvailabilityChangedHandler
  ]

# The adapters the Discord consumer reaches the outside world through: the
# server port and Discord's REST API. Nostrum calls the consumer without
# arguments, in a new process for each gateway event, so they cannot be
# passed to it and are wired here. The tests replace both with the mocks
# defined in test/test_helper.exs. gateway_sessions is what the health
# file process reads the shard sessions through; Bot.Application hands it
# over when it starts that process, which it does only outside tests.
if config_env() == :test do
  config :bot,
    server: Bot.ServerMock,
    discord_api: Bot.DiscordApiMock,
    gateway_sessions: Bot.GatewaySessionsMock

  # config/runtime.exs reads nothing in tests, so the API token the server
  # client sends is fixed here, never taken from the environment.
  config :bot, server_api_token: "test-bot-api-token-0123456789abcdef"
else
  config :bot,
    server: Bot.Discord.Infrastructure.ServerClient,
    discord_api: Bot.Discord.Infrastructure.NostrumApi,
    gateway_sessions: Bot.Discord.Infrastructure.NostrumGatewaySessions
end

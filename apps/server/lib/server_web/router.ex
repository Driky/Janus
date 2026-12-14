defmodule ServerWeb.Router do
  use ServerWeb, :router

  pipeline :api_spec do
    plug OpenApiSpex.Plug.PutApiSpec, module: ServerWeb.ApiSpec
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  # The domain event stream answers server-sent events only (the format is
  # registered with MIME in config/config.exs).
  pipeline :event_stream do
    plug :accepts, ["event-stream"]
  end

  pipeline :api_token do
    plug ServerWeb.RequireApiToken
  end

  # After the token check, so the body of a request without a valid token
  # is never read: it gets 401 whatever its body, and an anonymous client
  # cannot make the server decode one.
  #
  # `length` caps the body at 64 KB, far below Plug.Parsers' default of
  # 8 MB. The largest body the API takes is a draft event: a description of
  # at most 4000 and a title of at most 100, counted in graphemes (the spec's
  # maxLength, which OpenApiSpex checks with String.length/1), an
  # idempotency key of at most 100, a Discord server, a schedule and two
  # IDs. A grapheme can take many bytes, so the spec alone
  # does not bound the body's size: the estimate of about 16 KB at most (4
  # bytes a character) relies on Discord's own caps on the form the bot
  # reads a draft from. Anything near the cap is not a client of ours, and a
  # larger body, even one the spec would take, gets 413 before it is read
  # any further.
  pipeline :parse_body do
    plug Plug.Parsers,
      parsers: [:urlencoded, :multipart, :json],
      pass: ["*/*"],
      length: 65_536,
      json_decoder: Phoenix.json_library()
  end

  # No parser runs here, so not even the query string is parsed: a route in
  # this scope that needs params must add a pipeline with Plug.Parsers.
  scope "/", ServerWeb do
    pipe_through [:api_spec, :api]

    get "/health", HealthController, :show
  end

  # The token check runs before content negotiation, so a request without a
  # valid token gets 401 before `accepts` could answer 406, and before the
  # body is parsed. The spec goes on the conn first, so the 401 can be
  # checked against it like any response.
  #
  # `accepts` runs before the params are parsed, so it reads only the Accept
  # header: the `_format` query parameter does not choose the format here.
  scope "/api", ServerWeb do
    pipe_through [:api_spec, :api_token, :api, :parse_body]

    get "/ping", PingController, :show
    post "/persons/discord", DiscordPersonController, :resolve
    get "/persons/:person_id/discord-account", PersonDiscordAccountController, :show

    get "/persons/discord/:discord_user_id/new-event-defaults",
        NewEventDefaultsController,
        :show

    get "/persons/discord/:discord_user_id/events/:event_id/draft-again-defaults",
        DraftAgainDefaultsController,
        :show

    get "/persons/discord/:discord_user_id/discord-servers/:discord_server_id/events",
        EventsByNameController,
        :index

    put "/discord-servers/:discord_server_id/forum-channel", ForumChannelController, :update
    get "/discord-servers/:discord_server_id/events", EventListController, :index
    post "/events", EventController, :draft
    get "/events/:event_id", EventController, :show
    get "/events/:event_id/personal-view", PersonalEventViewController, :show
    get "/events/:event_id/roster", EventRosterController, :show
    post "/events/:event_id/publish", EventController, :publish
    post "/events/:event_id/declare-interest", EventController, :declare_interest
    post "/events/:event_id/confirm-attendance", EventController, :confirm_attendance
    post "/events/:event_id/decline-participation", EventController, :decline_participation
    post "/events/:event_id/withdraw", EventController, :withdraw_participation
    post "/events/:event_id/cancel", EventController, :cancel
    put "/events/:event_id/place", EventController, :set_place
    put "/events/:event_id/date", EventController, :set_date
    post "/events/:event_id/reschedule", EventController, :reschedule
    put "/events/:event_id/forum-post", EventController, :record_forum_post
    post "/events/:event_id/date-polls", DatePollController, :open
    get "/events/:event_id/date-poll", DatePollController, :show
    put "/events/:event_id/date-poll/ballot", DatePollController, :vote
    post "/events/:event_id/date-poll/close", DatePollController, :close
    post "/events/:event_id/date-poll/pick", DatePollController, :pick
  end

  # The same order as above: the token check before content negotiation. No
  # body parser, since the stream takes no body.
  scope "/api", ServerWeb do
    pipe_through [:api_spec, :api_token, :event_stream]

    get "/domain-events", DomainEventStreamController, :stream
  end

  # The checkpoint each consumer of the domain event stream saves, so that
  # it resumes after it once it restarts.
  scope "/api", ServerWeb do
    pipe_through [:api_spec, :api_token, :api, :parse_body]

    get "/domain-events/consumers/:consumer/position", ConsumerPositionController, :show
    put "/domain-events/consumers/:consumer/position", ConsumerPositionController, :update
    delete "/domain-events/consumers/:consumer/position", ConsumerPositionController, :delete
    post "/domain-events/consumers/:consumer/crashes", StreamCrashController, :create
    post "/domain-events/consumers/:consumer/frozen-events", FrozenEventController, :freeze
    post "/domain-events/consumers/:consumer/held", FrozenEventController, :hold

    post "/domain-events/consumers/:consumer/frozen-events/:event_id/retry",
         FrozenEventController,
         :retry

    post "/domain-events/consumers/:consumer/one-time-effects/claims",
         OneTimeEffectController,
         :claim

    post "/domain-events/consumers/:consumer/one-time-effects/completions",
         OneTimeEffectController,
         :complete

    put "/domain-events/consumers/:consumer/parked/:position/replay",
        ParkedStreamMessageController,
        :report_replay
  end
end

defmodule Bot.Application do
  @moduledoc false

  # The composition root: it starts the Discord context, so it sits beside
  # it as a boundary of its own. It names the context's supervised processes
  # (the guild fetch supervisor, Nostrum's bot, the health file process, the
  # status card edits with the task supervisor of their redraws, and the
  # domain event stream's supervisor) without the context exporting
  # them, which only the composition root may do (see Bot.Discord).
  #
  # The adapters the consumer uses (the server port and Discord's REST API)
  # are wired in config/config.exs instead: Nostrum calls the consumer
  # without arguments, in a new process for each gateway event, so the
  # application environment is the only way to hand them over.
  use Boundary, deps: [Bot.Discord]

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      # The guild fetches run under it, so it starts in tests as well.
      Bot.Discord.Infrastructure.GuildFetchSupervisor
      | discord_children(Application.fetch_env!(:bot, :connect_to_discord))
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: Bot.Supervisor)
  end

  # Nostrum itself is not started in tests (see mix.exs), so neither is
  # its bot (Bot.Discord.Infrastructure.NostrumBot), which connects to
  # Discord and hands the consumer its gateway events, nor the health file
  # process that reads its shard sessions.
  defp discord_children(true = _connect_to_discord) do
    health_file_options =
      :bot
      |> Application.fetch_env!(:health_file)
      |> Keyword.put(:gateway_sessions, Application.fetch_env!(:bot, :gateway_sessions))

    [
      Bot.Discord.Infrastructure.NostrumBot,
      {Bot.Discord.Infrastructure.HealthFile, health_file_options},
      {Bot.Discord.Infrastructure.StatusCardEditsSupervisor, status_card_edits_options()},
      {Bot.Discord.Infrastructure.DomainEventStreamSupervisor, domain_event_stream_options()}
    ]
  end

  defp discord_children(false = _connect_to_discord), do: []

  # The status card edits, which the RosterChanged, ParticipationDeclined
  # and PlaceSet handlers mark a card changed in, run before the stream
  # that calls the handlers, under a supervisor of their own with the task
  # supervisor of their redraws (see StatusCardEditsSupervisor), beside the
  # stream's supervisor rather than under it: a crash of the stream, which
  # restarts from its checkpoint, need not forget the cards waiting for a
  # redraw, and a crash of the edits does not count against the stream's
  # restart intensity. Each redraw gets the stream's handler timeout, which
  # is the deadline the drawing of an event post computes.
  defp status_card_edits_options do
    :bot
    |> Application.fetch_env!(:status_card_edits)
    |> Keyword.put(
      :timeout,
      Keyword.fetch!(Application.fetch_env!(:bot, :domain_event_stream), :handler_timeout)
    )
  end

  # The stream reads the server's domain events with the same base URL and
  # API token as the server client, and hands them to the handlers in
  # config/config.exs. It runs under a supervisor of its own, with the task
  # supervisor its handlers run under (see DomainEventStreamSupervisor).
  # It starts with the other Discord children, since its handlers will post
  # to Discord, and so not in tests, which start it themselves against a
  # local server.
  defp domain_event_stream_options do
    :bot
    |> Application.fetch_env!(:domain_event_stream)
    |> Keyword.merge(
      base_url: Application.fetch_env!(:bot, :server_base_url),
      api_token: Application.fetch_env!(:bot, :server_api_token),
      handlers: Application.fetch_env!(:bot, :domain_event_handlers)
    )
  end
end

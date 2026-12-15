defmodule Server.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  # The composition root: it starts the core and the web layer, so it sits
  # beside them as a top-level boundary rather than inside Server. It names
  # modules that Server and ServerWeb do not export (Server.Repo,
  # ServerWeb.Telemetry) as children to supervise, which only the composition
  # root may do: boundary checks calls, not module names used as values.
  use Boundary, top_level?: true, deps: [Server, ServerWeb]

  use Application

  alias Server.Application.DomainEventHandlers

  @impl true
  def start(_type, _args) do
    children =
      [
        ServerWeb.Telemetry,
        Server.Repo,
        # Runs the in-process handlers of domain events after commit.
        {Server.DomainEvents.Bus, handlers: DomainEventHandlers.wiring()},
        {Phoenix.PubSub, name: Server.PubSub}
      ] ++
        retention() ++
        frozen_event_retries() ++
        took_place_scheduler() ++
        archiving_scheduler() ++
        poll_deadline_scheduler() ++
        poll_bump_scheduler() ++
        [
          # Start to serve requests, typically the last entry
          ServerWeb.Endpoint
        ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Server.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Deletes the outbox rows past the window that every consumer with a
  # checkpoint has read. The tests run it themselves.
  defp retention do
    options = Application.fetch_env!(:janus_server, Server.DomainEvents.Retention)
    {enabled?, options} = Keyword.pop!(options, :enabled)
    if enabled?, do: [{Server.DomainEvents.Retention, options}], else: []
  end

  # Retries the heads of the frozen Events, and asks again for a replay
  # that got no outcome. The tests run it themselves.
  defp frozen_event_retries do
    options = Application.fetch_env!(:janus_server, Server.DomainEvents.FrozenEventRetries)
    {enabled?, options} = Keyword.pop!(options, :enabled)
    if enabled?, do: [{Server.DomainEvents.FrozenEventRetries, options}], else: []
  end

  # Marks the scheduled events whose end has passed as took place. The
  # tests run it themselves.
  defp took_place_scheduler do
    options =
      Application.fetch_env!(
        :janus_server,
        Server.EventPlanning.Infrastructure.TookPlaceScheduler
      )

    {enabled?, options} = Keyword.pop!(options, :enabled)
    if enabled?, do: [{Server.EventPlanning.Infrastructure.TookPlaceScheduler, options}], else: []
  end

  # Archives the events that took place whose archiving delay has passed.
  # The tests run it themselves.
  defp archiving_scheduler do
    options =
      Application.fetch_env!(
        :janus_server,
        Server.EventPlanning.Infrastructure.ArchivingScheduler
      )

    {enabled?, options} = Keyword.pop!(options, :enabled)
    if enabled?, do: [{Server.EventPlanning.Infrastructure.ArchivingScheduler, options}], else: []
  end

  # Closes the open date polls whose deadline has passed. The tests run it
  # themselves.
  defp poll_deadline_scheduler do
    options =
      Application.fetch_env!(
        :janus_server,
        Server.EventPlanning.Infrastructure.PollDeadlineScheduler
      )

    {enabled?, options} = Keyword.pop!(options, :enabled)

    if enabled?,
      do: [{Server.EventPlanning.Infrastructure.PollDeadlineScheduler, options}],
      else: []
  end

  # Records the bumps due of the open date polls. The tests run it
  # themselves.
  defp poll_bump_scheduler do
    options =
      Application.fetch_env!(
        :janus_server,
        Server.EventPlanning.Infrastructure.PollBumpScheduler
      )

    {enabled?, options} = Keyword.pop!(options, :enabled)
    if enabled?, do: [{Server.EventPlanning.Infrastructure.PollBumpScheduler, options}], else: []
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    ServerWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end

defmodule Server.EventPlanning do
  @moduledoc """
  The Event Planning bounded context, core: the events a group plans
  together, from a private draft to an archived post.

  This module is the context's public API, the one the web layer calls. Its
  layers are the sub-boundaries `Server.EventPlanning.Domain`,
  `Server.EventPlanning.Application` and
  `Server.EventPlanning.Infrastructure` (see `Server.Layer`). Its tables
  live in the Postgres schema `event_planning`.
  """

  # Interface code may use domain types, never the layers' modules that act
  # on them. The web layer reads the Event this API returns, and asks its
  # Schedule for the instant it ends.
  use Boundary,
    deps: [Server.Repo, Server.DomainEvents],
    exports: [Domain.Event, Domain.Schedule]

  alias Server.EventPlanning.Application.DraftEvent
  alias Server.EventPlanning.Application.GetEvent
  alias Server.EventPlanning.Application.LatestTimeZone
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Infrastructure.EctoEventRepository

  @doc """
  Drafts an event, private to its organizers until it is published, and
  records `EventDrafted`, at `now` (the current instant by default), which
  its start may not be before, and says whether it drafted the event or
  answered a retry with the event its first request drafted; see
  `Server.EventPlanning.Application.DraftEvent`.
  """
  @spec draft_event(DraftEvent.input(), DateTime.t()) ::
          {:ok, Event.t(), DraftEvent.outcome()} | {:error, DraftEvent.error()}
  def draft_event(input, now \\ DateTime.utc_now()),
    do: DraftEvent.run(EctoEventRepository, input, now)

  @doc """
  The event as the acting Person, or a reader acting for no Person (nil),
  may see it; see `Server.EventPlanning.Application.GetEvent`.
  """
  @spec get_event(GetEvent.input()) :: {:ok, Event.t()} | {:error, :not_found}
  def get_event(input), do: GetEvent.run(EctoEventRepository, input)

  @doc """
  The time zone of the event drafted last in the Discord server
  `discord_server_id`, or nil when none was.
  """
  @spec latest_time_zone(String.t()) :: {:ok, String.t() | nil}
  def latest_time_zone(discord_server_id),
    do: LatestTimeZone.run(EctoEventRepository, discord_server_id)
end

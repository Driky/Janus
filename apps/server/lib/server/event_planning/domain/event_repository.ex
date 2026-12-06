defmodule Server.EventPlanning.Domain.EventRepository do
  @moduledoc """
  Where events are kept, with the requests that drafted them. The
  infrastructure layer implements it over Postgres; the use cases reach
  storage only through it.
  """

  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.DraftRequest
  alias Server.EventPlanning.Domain.Event
  alias Server.EventPlanning.Domain.EventDrafted
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.PersonId

  @doc "A new, unused EventId, so an event has its ID before it is stored."
  @callback next_id() :: EventId.t()

  @doc """
  Stores a new draft, the request that drafted it and the domain events
  drafting it recorded, all or nothing. Refused when the acting Person
  already used the request's idempotency key, which happens when two
  requests with one key race: nothing is stored then.
  """
  @callback add_draft(Event.t(), DraftRequest.t(), [EventDrafted.t()]) ::
              :ok | {:error, :idempotency_key_taken}

  @doc "The event with the ID, whoever may see it."
  @callback fetch(EventId.t()) :: {:ok, Event.t()} | {:error, :not_found}

  @doc "The request the acting Person made under the idempotency key, if any."
  @callback find_draft_request(PersonId.t(), IdempotencyKey.t()) ::
              {:ok, DraftRequest.t()} | {:error, :not_found}

  @doc """
  The time zone of the event drafted last in the Discord server, or nil
  when none was, or none drafted there has a schedule.
  """
  @callback latest_time_zone(DiscordServerId.t()) :: String.t() | nil
end

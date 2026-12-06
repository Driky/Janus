defmodule Server.EventPlanning.Domain.Event do
  @moduledoc """
  The Event aggregate: a gathering a group plans together, in the Discord
  server whose forum it is posted in. It has at least one organizer, the
  Person who drafted it first, and its status follows the lifecycle of
  `Server.EventPlanning.Domain.EventStatus`.

  An event starts as a draft with a fixed date (`draft/6`). The schedule,
  place, commitment deadline, settings, invite links and forum post join
  it with the stories that use them.
  """

  alias Server.EventPlanning.Domain.Description
  alias Server.EventPlanning.Domain.DiscordServerId
  alias Server.EventPlanning.Domain.EventDate
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.EventStatus
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Title

  @enforce_keys [
    :id,
    :discord_server_id,
    :status,
    :title,
    :description,
    :date,
    :organizer_ids
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: EventId.t(),
          discord_server_id: DiscordServerId.t(),
          status: EventStatus.t(),
          title: Title.t(),
          description: Description.t(),
          date: EventDate.t(),
          organizer_ids: [PersonId.t(), ...]
        }

  @doc """
  Drafts an event with a fixed date: a draft, private to its organizers
  until it is published, whose one organizer is `drafter`.
  """
  @spec draft(
          EventId.t(),
          DiscordServerId.t(),
          PersonId.t(),
          Title.t(),
          Description.t(),
          EventDate.t()
        ) ::
          {t(), nil}
  def draft(
        %EventId{} = id,
        %DiscordServerId{} = discord_server_id,
        %PersonId{} = drafter,
        %Title{} = title,
        %Description{} = description,
        %EventDate{} = date
      ) do
    event = %__MODULE__{
      id: id,
      discord_server_id: discord_server_id,
      status: :draft,
      title: title,
      description: description,
      date: date,
      organizer_ids: [drafter]
    }

    {event, nil}
  end
end

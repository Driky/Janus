defmodule Bot.Discord.Domain.Event do
  @moduledoc """
  An event as the server lets the reader see it, as plain data: its ID, a
  UUID, its title and description, its status in the lifecycle as the
  server names it (`draft`, `scheduled`, ...), its schedule, nil while it
  has no start yet, the Discord server it belongs to, its forum post
  reference, nil for a draft, and its organizers, in order.
  """

  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventOrganizer
  alias Bot.Discord.Domain.EventSchedule

  @enforce_keys [:event_id, :title, :description, :status, :schedule]
  defstruct @enforce_keys ++ [discord_server_id: nil, forum_post: nil, organizers: []]

  @type t :: %__MODULE__{
          event_id: String.t(),
          title: String.t(),
          description: String.t(),
          status: String.t(),
          schedule: EventSchedule.t() | nil,
          discord_server_id: String.t() | nil,
          forum_post: EventForumPost.t() | nil,
          organizers: [EventOrganizer.t()]
        }

  @doc """
  When the event was created, in Unix milliseconds: the server's EventId
  is a UUIDv7, whose first 48 bits are its creation time.
  """
  @spec created_at(t()) :: integer()
  def created_at(%__MODULE__{event_id: event_id}) do
    <<high::binary-size(8), "-", low::binary-size(4), _rest::binary>> = event_id
    String.to_integer(high <> low, 16)
  end
end

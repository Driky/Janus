defmodule Bot.Discord.Domain.Event do
  @moduledoc """
  An event as the server lets the reader see it, as plain data: its ID, a
  UUID, its title and description, its status in the lifecycle as the
  server names it (`draft`, `scheduled`, ...), and its schedule, nil while
  it has no start yet.
  """

  alias Bot.Discord.Domain.EventSchedule

  @enforce_keys [:event_id, :title, :description, :status, :schedule]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          event_id: String.t(),
          title: String.t(),
          description: String.t(),
          status: String.t(),
          schedule: EventSchedule.t() | nil
        }
end

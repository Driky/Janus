defmodule Bot.Discord.Domain.EventListEntry do
  @moduledoc """
  One event of an event list, as the server lets the reader see it, as
  plain data: its ID, a UUID, its title, its status in the lifecycle as
  the server names it (`draft`, `scheduled`, ...), its mode, `:fixed_date`
  or `:call_for_interest`, its schedule, nil while it has no start yet,
  and the reader's own participation status in it as the server names it
  (so far `interested`, `going`, `declined` or `withdrawn`), nil while
  they have none. Lighter than the `Bot.Discord.Domain.Event`, it is what
  `/event view` suggests as the member types an event's name.
  """

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventSchedule

  @enforce_keys [:event_id, :title, :status, :mode, :schedule, :participation_status]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          event_id: String.t(),
          title: String.t(),
          status: String.t(),
          mode: Event.mode(),
          schedule: EventSchedule.t() | nil,
          participation_status: String.t() | nil
        }
end

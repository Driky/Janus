defmodule Bot.Discord.Domain.EventListPage do
  @moduledoc """
  One page of the event list of a Discord server, as the server lets the
  reader see it, as plain data: at most 25 event list entries
  (`Bot.Discord.Domain.EventListEntry`), newest drafted first, and
  whether events the reader may see lie beyond the page on either side,
  older (`has_older`) or newer (`has_newer`). `/events` shows it.
  """

  alias Bot.Discord.Domain.EventListEntry

  @enforce_keys [:entries, :has_older, :has_newer]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          entries: [EventListEntry.t()],
          has_older: boolean(),
          has_newer: boolean()
        }
end

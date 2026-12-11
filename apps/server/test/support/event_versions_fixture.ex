defmodule Server.EventVersionsFixture do
  @moduledoc """
  Reads the Event version of an Event as the store holds it: on the Event's
  row, and on each outbox row about the Event.
  """

  # Test support, so its checks are off like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Server.Repo

  @doc """
  The Event version of the Event `event_id`, on its row, and the Event
  versions of its outbox rows, in outbox order.
  """
  @spec versions(Ecto.UUID.t()) :: {non_neg_integer(), [pos_integer()]}
  def versions(event_id) do
    %{rows: [[event_version]]} =
      Repo.query!("SELECT version FROM event_planning.events WHERE id = $1", [
        Ecto.UUID.dump!(event_id)
      ])

    %{rows: rows} =
      Repo.query!(
        "SELECT event_version FROM domain_events.outbox WHERE payload->>'event_id' = $1 " <>
          "ORDER BY transaction_id, sequence",
        [event_id]
      )

    {event_version, List.flatten(rows)}
  end
end

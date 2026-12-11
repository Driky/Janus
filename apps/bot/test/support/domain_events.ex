defmodule Bot.Test.DomainEvents do
  @moduledoc """
  Domain events as the server streams them, for the tests of the domain
  event stream and of its dispatcher: the decoded struct a handler gets,
  and the envelope JSON a stream message's data holds.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Janus.Client.RosterChanged
  alias Janus.Client.RosterChangedData

  @occurred_at "2026-12-01T18:30:00Z"
  @planned_event_id "0193f1a2-7b3c-7def-8123-456789abcdef"

  @doc """
  A `RosterChanged` domain event whose envelope ID is `id`, as the client
  decodes it. Its Event version is `event_version`, by default the last
  group of `id` read as a number, so domain events built in the order of
  their IDs come in the order of their versions, as the server sends an
  Event's domain events.
  """
  @spec roster_changed(String.t(), pos_integer() | nil) :: RosterChanged.t()
  def roster_changed(id, event_version \\ nil) do
    {:ok, occurred_at, 0} = DateTime.from_iso8601(@occurred_at)

    %RosterChanged{
      id: id,
      event_id: @planned_event_id,
      event_version: event_version || version_of(id),
      type: "RosterChanged",
      occurred_at: occurred_at,
      data: %RosterChangedData{event_id: @planned_event_id}
    }
  end

  @doc "The JSON envelope of `roster_changed/2`, as a message's data."
  @spec roster_changed_json(String.t(), pos_integer() | nil) :: String.t()
  def roster_changed_json(id, event_version \\ nil) do
    JSON.encode!(%{
      "type" => "RosterChanged",
      "id" => id,
      "event_id" => @planned_event_id,
      "event_version" => event_version || version_of(id),
      "occurred_at" => @occurred_at,
      "data" => %{"event_id" => @planned_event_id}
    })
  end

  # The last group of a UUID, a number from 1 as the tests write their IDs.
  defp version_of(id) do
    [_time_low, _time_mid, _version, _variant, node] = String.split(id, "-")
    max(String.to_integer(node, 16), 1)
  end
end

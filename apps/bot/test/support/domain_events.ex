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

  @doc "A `RosterChanged` domain event whose envelope ID is `id`, as the client decodes it."
  @spec roster_changed(String.t()) :: RosterChanged.t()
  def roster_changed(id) do
    {:ok, occurred_at, 0} = DateTime.from_iso8601(@occurred_at)

    %RosterChanged{
      id: id,
      event_id: @planned_event_id,
      event_version: 1,
      type: "RosterChanged",
      occurred_at: occurred_at,
      data: %RosterChangedData{event_id: @planned_event_id}
    }
  end

  @doc "The JSON envelope of `roster_changed/1`, as a message's data."
  @spec roster_changed_json(String.t()) :: String.t()
  def roster_changed_json(id) do
    JSON.encode!(%{
      "type" => "RosterChanged",
      "id" => id,
      "event_id" => @planned_event_id,
      "event_version" => 1,
      "occurred_at" => @occurred_at,
      "data" => %{"event_id" => @planned_event_id}
    })
  end
end

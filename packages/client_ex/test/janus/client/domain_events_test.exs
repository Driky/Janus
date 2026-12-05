defmodule Janus.Client.DomainEventsTest do
  use ExUnit.Case, async: true

  alias Janus.Client.Decoder
  alias Janus.Client.EventCancelled
  alias Janus.Client.EventCancelledData
  alias Janus.Client.RosterChanged
  alias Janus.Client.RosterChangedData

  @id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"
  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @occurred_at "2026-12-05T10:00:00Z"

  # No operation returns a domain event yet, yet the generator writes a
  # struct for each variant and its payload, as for any response schema.
  for {variant, data} <- [
        {RosterChanged, RosterChangedData},
        {EventCancelled, EventCancelledData}
      ] do
    test "the generated client decodes a #{inspect(variant)} into its struct" do
      variant = unquote(variant)
      data = unquote(data)
      type = variant |> Module.split() |> List.last()
      expected_occurred_at = ~U[2026-12-05 10:00:00Z]

      envelope = %{
        "type" => type,
        "id" => @id,
        "occurred_at" => @occurred_at,
        "data" => %{"event_id" => @event_id}
      }

      expected =
        struct!(variant,
          type: type,
          id: @id,
          occurred_at: expected_occurred_at,
          data: struct!(data, event_id: @event_id)
        )

      assert Decoder.decode(envelope, {variant, :t}) == {:ok, expected}
    end
  end
end

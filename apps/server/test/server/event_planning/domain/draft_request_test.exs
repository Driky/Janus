defmodule Server.EventPlanning.Domain.DraftRequestTest do
  use ExUnit.Case, async: true

  alias Server.EventPlanning.Domain.DraftRequest
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.IdempotencyKey
  alias Server.EventPlanning.Domain.PersonId

  @first_request %DraftRequest{
    acting_person_id: PersonId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"),
    idempotency_key: IdempotencyKey.new!("discord-interaction:1300000000000000020"),
    event_id: EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"),
    discord_server_id: "1100000000000000001",
    title: "Picnic by the lake",
    description: "Bring something to share.",
    mode: "fixed_date",
    starts_at: ~U[2027-06-12 16:00:00Z],
    time_zone: "Europe/Paris",
    duration_minutes: 180,
    drafted_again_from: nil
  }

  # A retry carries the same request; only the event a new draft would
  # make differs, since its ID is minted for each attempt.
  test "takes a request that differs only by the event it would draft as the same request" do
    retry = %{@first_request | event_id: EventId.new!("0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5d")}

    assert DraftRequest.same_request?(@first_request, retry)
  end

  for {field, other_value} <- [
        {:discord_server_id, "1100000000000000002"},
        {:title, "Picnic by the river"},
        {:description, ""},
        {:starts_at, ~U[2027-06-12 17:00:00Z]},
        {:time_zone, "Europe/London"},
        {:duration_minutes, 120},
        {:drafted_again_from, "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5e"}
      ] do
    test "takes a request with another #{field} as another request" do
      other_request = Map.put(@first_request, unquote(field), unquote(Macro.escape(other_value)))

      refute DraftRequest.same_request?(@first_request, other_request)
    end
  end
end

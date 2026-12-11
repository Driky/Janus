defmodule Server.EventPlanning.Infrastructure.PlaceSetContractTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.Reference
  alias Server.DomainEvents.Contract
  alias Server.EventPlanning.Domain.EventId
  alias Server.EventPlanning.Domain.PersonId
  alias Server.EventPlanning.Domain.Place
  alias Server.EventPlanning.Domain.PlaceSet
  alias ServerWeb.ApiSpec

  @event_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5c"
  @person_id "0193a3b4-7c1e-7d2f-8a9b-0c1d2e3f4a5b"

  # The outbox row the bot's domain event stream reads, sent as it was
  # recorded: its payload must be the spec's PlaceSetData, the event's and
  # the organizer's IDs and the place as kept, null once it is cleared.
  for {label, place} <- [{"a place", "The lakeside pavilion"}, {"a cleared place", nil}] do
    test "maps PlaceSet with #{label} to a payload the spec's PlaceSetData takes" do
      place = unquote(place)

      place_set = %PlaceSet{
        event_id: EventId.new!(@event_id),
        person_id: PersonId.new!(@person_id),
        place: domain_place(place)
      }

      expected_type = "PlaceSet"
      expected_payload = %{"event_id" => @event_id, "person_id" => @person_id, "place" => place}
      spec = ApiSpec.spec()
      data_schema = %Reference{"$ref": "#/components/schemas/PlaceSetData"}

      payload = place_set |> Contract.payload() |> JSON.encode!() |> JSON.decode!()

      assert {Contract.type(place_set), payload,
              OpenApiSpex.cast_value(payload, data_schema, spec)} ==
               {expected_type, expected_payload,
                {:ok, %{event_id: @event_id, person_id: @person_id, place: place}}}
    end
  end

  # The place as the domain keeps it: none, or the value object.
  defp domain_place(nil), do: nil
  defp domain_place(place), do: Place.new!(place)
end

defmodule ServerWeb.Schemas.DomainEventTest do
  use ExUnit.Case, async: true

  alias OpenApiSpex.{Discriminator, Reference}
  alias ServerWeb.ApiSpec

  # No operation references the envelope yet (the event stream comes later),
  # so the spec must register it by itself for the clients to be generated
  # from it.
  test "the spec holds the DomainEvent envelope, a oneOf of its variants keyed by type" do
    envelope_name = "DomainEvent"
    roster_changed_ref = "#/components/schemas/RosterChanged"
    event_cancelled_ref = "#/components/schemas/EventCancelled"

    expected_discriminator = %Discriminator{
      propertyName: "type",
      mapping: %{"RosterChanged" => roster_changed_ref, "EventCancelled" => event_cancelled_ref}
    }

    envelope = ApiSpec.spec().components.schemas[envelope_name]

    variant_refs = for %Reference{"$ref": ref} <- envelope.oneOf, do: ref

    assert variant_refs == [roster_changed_ref, event_cancelled_ref]
    assert envelope.discriminator == expected_discriminator
  end
end

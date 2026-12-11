defmodule ServerWeb.Schemas.EventCancelledData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "EventCancelledData",
      "The payload of an EventCancelled domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event that was cancelled."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The PersonId of the organizer who cancelled the event."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

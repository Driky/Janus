defmodule ServerWeb.Schemas.PlaceSetData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "PlaceSetData",
      "The payload of a PlaceSet domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event whose place was set."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The PersonId of the organizer who set the place."
        },
        place: %Schema{
          type: :string,
          nullable: true,
          description:
            "The place as the server keeps it, trimmed of the whitespace around it, or null when it was cleared."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

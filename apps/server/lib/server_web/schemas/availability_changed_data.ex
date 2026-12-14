defmodule ServerWeb.Schemas.AvailabilityChangedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "AvailabilityChangedData",
      "The payload of an AvailabilityChanged domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event whose date poll was voted on."
        },
        date_poll_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The date poll whose ballot changed."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The PersonId of the participant whose ballot changed."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

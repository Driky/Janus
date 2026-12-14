defmodule ServerWeb.Schemas.AvailabilitySubmittedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "AvailabilitySubmittedData",
      "The payload of an AvailabilitySubmitted domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event whose date poll was voted on."
        },
        date_poll_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The date poll the ballot was cast in."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The PersonId of the participant who voted."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

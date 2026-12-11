defmodule ServerWeb.Schemas.ParticipationDeclinedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "ParticipationDeclinedData",
      "The payload of a ParticipationDeclined domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event the Person answered Can't make it to."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The PersonId of the Person who answered Can't make it."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

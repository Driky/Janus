defmodule ServerWeb.Schemas.ParticipantWithdrewData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "ParticipantWithdrewData",
      "The payload of a ParticipantWithdrew domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event the participant withdrew from."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The PersonId of the participant who withdrew."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

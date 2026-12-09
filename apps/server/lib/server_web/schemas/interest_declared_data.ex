defmodule ServerWeb.Schemas.InterestDeclaredData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "InterestDeclaredData",
      "The payload of an InterestDeclared domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event the Person declared interest in."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The PersonId of the Person who declared interest."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

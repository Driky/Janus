defmodule ServerWeb.Schemas.AttendanceConfirmedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "AttendanceConfirmedData",
      "The payload of an AttendanceConfirmed domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event the participant confirmed they are Going to."
        },
        person_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The PersonId of the participant who confirmed they are Going."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

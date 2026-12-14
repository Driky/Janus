defmodule ServerWeb.Schemas.DateChosenData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "DateChosenData",
      "The payload of a DateChosen domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event whose date was chosen."
        },
        date_poll_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The date poll the chosen date option belongs to."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

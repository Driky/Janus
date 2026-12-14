defmodule ServerWeb.Schemas.DatePollClosedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "DatePollClosedData",
      "The payload of a DatePollClosed domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event whose date poll was closed."
        },
        date_poll_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The date poll closed."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

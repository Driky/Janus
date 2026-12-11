defmodule ServerWeb.Schemas.EventArchivedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "EventArchivedData",
      "The payload of an EventArchived domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event archived."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

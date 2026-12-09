defmodule ServerWeb.Schemas.EventPublishedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "EventPublishedData",
      "The payload of an EventPublished domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event that was published."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

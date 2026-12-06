defmodule ServerWeb.Schemas.EventPublishedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema("EventPublishedData", "The payload of an EventPublished event.", %{
      event_id: %Schema{
        type: :string,
        format: :uuid,
        description:
          " it is no longer private to its organizers, and the bot posts it in the Discord server's forum.:The event that was published."
      }
    }),
    struct?: false,
    derive?: false
  )
end

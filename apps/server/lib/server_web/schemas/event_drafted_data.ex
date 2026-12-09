defmodule ServerWeb.Schemas.EventDraftedData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema("EventDraftedData", "The payload of an EventDrafted domain event.", %{
      event_id: %Schema{
        type: :string,
        format: :uuid,
        description: "The event that was drafted."
      }
    }),
    struct?: false,
    derive?: false
  )
end

defmodule ServerWeb.Schemas.EventTookPlaceData do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DomainEvent

  OpenApiSpex.schema(
    DomainEvent.data_schema(
      "EventTookPlaceData",
      "The payload of an EventTookPlace domain event.",
      %{
        event_id: %Schema{
          type: :string,
          format: :uuid,
          description: "The event that took place."
        }
      }
    ),
    struct?: false,
    derive?: false
  )
end

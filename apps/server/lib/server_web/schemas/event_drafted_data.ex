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
      },
      mode: %Schema{
        type: :string,
        enum: ["fixed_date", "call_for_interest"],
        description:
          "The mode the event was drafted in: fixed_date, or call_for_interest, with a tentative date or none, as the Event's mode."
      }
    }),
    struct?: false,
    derive?: false
  )
end

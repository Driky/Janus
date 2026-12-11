defmodule ServerWeb.Schemas.EventDrafted do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, EventDraftedData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "EventDrafted",
      "An organizer drafted an event, private to its organizers until it is published.",
      EventDraftedData,
      :event
    ),
    derive?: false
  )
end

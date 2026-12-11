defmodule ServerWeb.Schemas.EventCancelled do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, EventCancelledData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "EventCancelled",
      "An organizer cancelled an event.",
      EventCancelledData,
      :event
    ),
    derive?: false
  )
end

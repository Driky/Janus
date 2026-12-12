defmodule ServerWeb.Schemas.EventScheduled do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, EventScheduledData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "EventScheduled",
      "An organizer set the date of an event that was gauging interest or picking a date, fixing it for good: the event is scheduled.",
      EventScheduledData,
      :event
    ),
    derive?: false
  )
end

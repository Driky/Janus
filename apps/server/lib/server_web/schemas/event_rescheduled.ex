defmodule ServerWeb.Schemas.EventRescheduled do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, EventRescheduledData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "EventRescheduled",
      "An organizer moved the date of a scheduled event: the event stays scheduled with the new date, and every participant who was Going is Interested again, since their confirmation was for the old date.",
      EventRescheduledData,
      :event
    ),
    derive?: false
  )
end

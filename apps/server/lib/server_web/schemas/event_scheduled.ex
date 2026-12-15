defmodule ServerWeb.Schemas.EventScheduled do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, EventScheduledData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "EventScheduled",
      "The date of an event that was gauging interest or picking a date was fixed for good, by an organizer or by auto-accept at the poll deadline: the event is scheduled.",
      EventScheduledData,
      :event
    ),
    derive?: false
  )
end

defmodule ServerWeb.Schemas.AttendanceConfirmed do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{AttendanceConfirmedData, DomainEvent}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "AttendanceConfirmed",
      "A participant on a scheduled event's roster confirmed they are Going: an attendee, counted in its headcount and its cost splits. A RosterChanged follows it, in the same transaction.",
      AttendanceConfirmedData,
      :event
    ),
    derive?: false
  )
end

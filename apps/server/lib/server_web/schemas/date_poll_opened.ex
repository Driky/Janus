defmodule ServerWeb.Schemas.DatePollOpened do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DatePollOpenedData, DomainEvent}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "DatePollOpened",
      "An organizer opened a date poll on an event gauging interest, or picking a date with its poll closed: the event is picking a date, has no schedule, and the poll opened is its current poll.",
      DatePollOpenedData,
      :event
    ),
    derive?: false
  )
end

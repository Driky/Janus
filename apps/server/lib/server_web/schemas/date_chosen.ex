defmodule ServerWeb.Schemas.DateChosen do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, DateChosenData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "DateChosen",
      "One date option of the event's current date poll was chosen as the event's date, by an organizer who picked it or by auto-accept at the poll deadline; the EventScheduled that follows schedules the event with it.",
      DateChosenData,
      :event
    ),
    derive?: false
  )
end

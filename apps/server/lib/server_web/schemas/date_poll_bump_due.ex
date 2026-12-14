defmodule ServerWeb.Schemas.DatePollBumpDue do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DatePollBumpDueData, DomainEvent}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "DatePollBumpDue",
      "A bump of the event's open date poll is due: the bot posts it in the event post, mentioning the participants on the roster who have no ballot yet. Recorded at whole days before the poll deadline, by the poll's bump setting.",
      DatePollBumpDueData,
      :event
    ),
    derive?: false
  )
end

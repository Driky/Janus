defmodule ServerWeb.Schemas.ParticipationDeclined do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, ParticipationDeclinedData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "ParticipationDeclined",
      "A Person answered Can't make it to a published event: they are Declined, a participant off its roster. When they were on the roster, Interested or Going, a RosterChanged follows it, in the same transaction; a Person who had no participation never was on the roster, and none follows.",
      ParticipationDeclinedData,
      :event
    ),
    derive?: false
  )
end

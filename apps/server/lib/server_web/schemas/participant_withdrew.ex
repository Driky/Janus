defmodule ServerWeb.Schemas.ParticipantWithdrew do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, ParticipantWithdrewData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "ParticipantWithdrew",
      "A participant on a published event's roster, Interested or Going, withdrew from it: they are Withdrawn, a participant off its roster, and stay a participant. A RosterChanged follows it, in the same transaction. A consumer that tells the organizers reads the participant's current status before it does, since they may have come back by declaring interest since.",
      ParticipantWithdrewData,
      :event
    ),
    derive?: false
  )
end

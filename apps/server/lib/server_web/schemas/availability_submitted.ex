defmodule ServerWeb.Schemas.AvailabilitySubmitted do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, AvailabilitySubmittedData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "AvailabilitySubmitted",
      "A participant on the roster voted on the event's open date poll for the first time: the poll holds their ballot.",
      AvailabilitySubmittedData,
      :event
    ),
    derive?: false
  )
end

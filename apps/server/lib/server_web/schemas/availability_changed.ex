defmodule ServerWeb.Schemas.AvailabilityChanged do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, AvailabilityChangedData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "AvailabilityChanged",
      "A participant on the roster voted again on the event's open date poll with different answers, replacing their ballot whole; the same answers again record nothing.",
      AvailabilityChangedData,
      :event
    ),
    derive?: false
  )
end

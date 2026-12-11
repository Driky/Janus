defmodule ServerWeb.Schemas.EventTookPlace do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, EventTookPlaceData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "EventTookPlace",
      "A scheduled event took place: its end, its start plus its duration, has passed, and the server's scheduler marked it, so the follow-ups it unlocks, such as remaining expenses, can start. No Person acts.",
      EventTookPlaceData,
      :event
    ),
    derive?: false
  )
end

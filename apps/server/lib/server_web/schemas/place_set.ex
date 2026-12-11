defmodule ServerWeb.Schemas.PlaceSet do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, PlaceSetData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "PlaceSet",
      "An organizer set the place of an event, changed it or cleared it.",
      PlaceSetData,
      :event
    ),
    derive?: false
  )
end

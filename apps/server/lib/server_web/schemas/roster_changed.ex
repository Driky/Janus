defmodule ServerWeb.Schemas.RosterChanged do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, RosterChangedData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "RosterChanged",
      "An event's roster changed: someone joined it, or their participation changed.",
      RosterChangedData
    ),
    derive?: false
  )
end

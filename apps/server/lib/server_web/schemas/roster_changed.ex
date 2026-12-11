defmodule ServerWeb.Schemas.RosterChanged do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, RosterChangedData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "RosterChanged",
      "An event's roster changed: a Person joined it or left it, or a participant on it went from Interested to Going or back. It follows the domain event of the change, in the same transaction; a consumer reloads the roster it needs.",
      RosterChangedData,
      :event
    ),
    derive?: false
  )
end

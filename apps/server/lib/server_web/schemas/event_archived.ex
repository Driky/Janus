defmodule ServerWeb.Schemas.EventArchived do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, EventArchivedData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "EventArchived",
      "An event that took place is archived: it is Done, over for good, so its forum post gets the Done tag and is closed and locked. The server archives an event that took place with no expenses (so far every one, since no expense is recorded yet). No Person acts.",
      EventArchivedData,
      :event
    ),
    derive?: false
  )
end

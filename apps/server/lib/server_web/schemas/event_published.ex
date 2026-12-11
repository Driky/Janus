defmodule ServerWeb.Schemas.EventPublished do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.{DomainEvent, EventPublishedData}

  # A struct, so that casting an envelope shows which variant it resolved to.
  OpenApiSpex.schema(
    DomainEvent.variant_schema(
      "EventPublished",
      "An organizer published an event: it is no longer private to its organizers, and the bot posts it in the Discord server's forum.",
      EventPublishedData,
      :event
    ),
    derive?: false
  )
end

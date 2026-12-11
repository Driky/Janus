defmodule ServerWeb.Schemas.EventListPage do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "EventListPage",
      description:
        "One page of the event list of a Discord server, as the Person who reads it may see it: at most 25 events, newest drafted first (by EventId, a UUIDv7), and whether events they may see lie beyond the page on either side, which a client pages to with older_than (the page's last event_id) or newer_than (its first).",
      type: :object,
      properties: %{
        events: %Schema{
          type: :array,
          maxItems: 25,
          items: ServerWeb.Schemas.EventListEntry,
          description:
            "At most 25 events, newest drafted first, each with the reader's own status in it. Empty when the Discord server has no event the reader may see on this side of the page asked for."
        },
        has_older: %Schema{
          type: :boolean,
          description: "Whether events the reader may see were drafted before this page's."
        },
        has_newer: %Schema{
          type: :boolean,
          description: "Whether events the reader may see were drafted after this page's."
        }
      },
      required: [:events, :has_older, :has_newer],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end

defmodule ServerWeb.Schemas.NewEventDefaults do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "NewEventDefaults",
      description:
        "What the form of a new event is prefilled with for a Discord member in a Discord server, and whether an event can be drafted there.",
      type: :object,
      properties: %{
        time_zone: %Schema{
          type: :string,
          nullable: true,
          description:
            "The IANA time zone to prefill, such as Europe/Paris: the one the member's Person remembers (each draft with a zone remembers it as its organizer's), else the zone of the event drafted last in the Discord server that has one (a call for interest with no date has none), a private draft included (a zone name only, tied to no event or Person), else null, when the form starts empty."
        },
        has_forum_channel: %Schema{
          type: :boolean,
          description:
            "Whether the Discord server has a forum channel, which a Discord server admin sets with /setup. Without one, draftEvent refuses a draft there (409, reason no_forum_channel), so the form is not worth opening. False outside any Discord server."
        }
      },
      required: [:time_zone, :has_forum_channel],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end

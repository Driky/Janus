defmodule ServerWeb.Schemas.NewEventDefaults do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "NewEventDefaults",
      description:
        "What the form of a new event is prefilled with for a Discord member in a Discord server.",
      type: :object,
      properties: %{
        time_zone: %Schema{
          type: :string,
          nullable: true,
          description:
            "The IANA time zone to prefill, such as Europe/Paris: the one the member's Person remembers (each draft remembers its zone as its organizer's), else the zone of the event drafted last in the Discord server, a private draft included (a zone name only, tied to no event or Person), else null, when the form starts empty."
        }
      },
      required: [:time_zone],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end

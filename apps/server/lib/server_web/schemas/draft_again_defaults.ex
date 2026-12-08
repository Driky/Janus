defmodule ServerWeb.Schemas.DraftAgainDefaults do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "DraftAgainDefaults",
      description:
        "What the form of a new event is prefilled with when an organizer drafts again from a draft: the draft's own title, description, duration and time zone. There is no start: the draft's has passed, and the organizer types a new one.",
      type: :object,
      properties: %{
        title: %Schema{type: :string, description: "The draft's title."},
        description: %Schema{
          type: :string,
          description: "The draft's description, which may be empty."
        },
        duration_minutes: %Schema{
          type: :integer,
          minimum: 1,
          maximum: 43_200,
          nullable: true,
          description:
            "The draft's duration, in whole minutes, or null for a draft with no start yet (a call for interest), which has none."
        },
        time_zone: %Schema{
          type: :string,
          nullable: true,
          description:
            "The IANA time zone the draft's start was stated in, such as Europe/Paris, or null for a draft with no start yet (a call for interest), which has none."
        }
      },
      required: [:title, :description, :duration_minutes, :time_zone],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end

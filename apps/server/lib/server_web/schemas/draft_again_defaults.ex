defmodule ServerWeb.Schemas.DraftAgainDefaults do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "DraftAgainDefaults",
      description:
        "What the form of a new event is prefilled with when an organizer drafts again from a draft: the draft's own title, description, mode, duration and time zone. The mode says which form to open, a fixed date's or a call for interest's, so the new draft keeps the draft's mode. There is no start: the draft's has passed, and the organizer types a new one.",
      type: :object,
      properties: %{
        title: %Schema{type: :string, description: "The draft's title."},
        description: %Schema{
          type: :string,
          description: "The draft's description, which may be empty."
        },
        mode: %Schema{
          type: :string,
          enum: ["fixed_date", "call_for_interest"],
          description:
            "The draft's mode: fixed_date, or call_for_interest, with a tentative date or none."
        },
        duration_minutes: %Schema{
          type: :integer,
          minimum: 1,
          maximum: 43_200,
          nullable: true,
          description:
            "The draft's duration, in whole minutes, or null for a draft with no start yet (a call for interest with no date), which has none."
        },
        time_zone: %Schema{
          type: :string,
          nullable: true,
          description:
            "The IANA time zone the draft's start was stated in, such as Europe/Paris, or null for a draft with no start yet (a call for interest with no date), which has none."
        }
      },
      required: [:title, :description, :mode, :duration_minutes, :time_zone],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end

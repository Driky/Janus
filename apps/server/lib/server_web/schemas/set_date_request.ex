defmodule ServerWeb.Schemas.SetDateRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema
  alias ServerWeb.Schemas.DraftEventSchedule

  OpenApiSpex.schema(
    %{
      title: "SetDateRequest",
      description:
        "The Person setting the date of an event, and the date they state. It states no Discord server: only the event's organizers set its date, whatever their role in its Discord server.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person setting the date (PersonId, never a Discord ID): the bot sends the Person its interaction resolved, the web app the Person of its signed-in session."
        },
        schedule: DraftEventSchedule
      },
      required: [:acting_person_id, :schedule],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end

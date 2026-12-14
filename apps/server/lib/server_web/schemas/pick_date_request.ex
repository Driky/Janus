defmodule ServerWeb.Schemas.PickDateRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "PickDateRequest",
      description:
        "The Person picking the date of an event from its current date poll, and the date option they pick. It states no Discord server: only the event's organizers pick its date, whatever their role in its Discord server.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person picking the date (PersonId, never a Discord ID): the bot sends the Person its interaction resolved, the web app the Person of its signed-in session."
        },
        option_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The date option picked, by its ID in the event's current poll (DatePoll's options): any of them, whatever the tally says and whether or not anyone voted. One that is not the current poll's, such as an option of a poll it replaced, is refused with a 422 naming /option_id."
        }
      },
      required: [:acting_person_id, :option_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end

defmodule ServerWeb.Schemas.SetPlaceRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "SetPlaceRequest",
      description:
        "The Person setting the place of an event, and the place. It states no Discord server: only the event's organizers set its place, whatever their role in its Discord server.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person setting the place (PersonId, never a Discord ID): the bot sends the Person its interaction resolved, the web app the Person of its signed-in session."
        },
        place: %Schema{
          type: :string,
          nullable: true,
          description:
            "Where the event takes place, as its organizers write it. The server trims the whitespace around it and keeps at most 1024 characters as people see them (graphemes), Discord's limit on an embed field's value, where the place is shown; a longer one, or one holding U+0000, which the server cannot store, is refused with a 422 naming /place. Null, or a string that is empty or only whitespace, clears the place."
        }
      },
      required: [:acting_person_id, :place],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end

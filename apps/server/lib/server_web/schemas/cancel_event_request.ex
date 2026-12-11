defmodule ServerWeb.Schemas.CancelEventRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "CancelEventRequest",
      description:
        "The Person cancelling an event. It states no Discord server: only the event's organizers cancel it, whatever their role in its Discord server.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person cancelling the event (PersonId, never a Discord ID): the bot sends the Person its interaction resolved, the web app the Person of its signed-in session."
        },
        only_while_draft: %Schema{
          type: :boolean,
          default: false,
          description:
            "Whether the cancel was consented to only while the event is a draft, private to its organizers, as on the bot's confirmation drawn for a draft: true refuses it, recording nothing, once the event was published (409, reason no_longer_a_draft), since cancelling it would then be public. An event cancelled already is still answered as it is. False, or left out, cancels the event whatever its status before Took place."
        }
      },
      required: [:acting_person_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end

defmodule ServerWeb.Schemas.CloseDatePollRequest do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  OpenApiSpex.schema(
    %{
      title: "CloseDatePollRequest",
      description:
        "The Person closing an event's current date poll early, without picking a date, and the poll they mean. It states no Discord server: only the event's organizers close its poll, whatever their role in its Discord server.",
      type: :object,
      properties: %{
        acting_person_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The internal ID of the Person closing the poll (PersonId, never a Discord ID): the bot sends the Person its interaction resolved, the web app the Person of its signed-in session."
        },
        date_poll_id: %Schema{
          type: :string,
          format: :uuid,
          description:
            "The poll to close, by its ID (DatePoll's id): the one the Person saw when they asked, such as the poll the Close poll button was drawn for. One that is not the event's current poll, such as a poll replaced since, is refused as poll_changed, nothing being recorded: a poll closes for good, so one the Person did not see is never closed in its place."
        }
      },
      required: [:acting_person_id, :date_poll_id],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end

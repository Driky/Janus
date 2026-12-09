defmodule ServerWeb.Schemas.DraftEventConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # draftEvent's 409 only: the ErrorResponse's shape, plus a reason a
  # client tells the conflict apart by, as publishEvent's 409 has.
  OpenApiSpex.schema(
    %{
      title: "DraftEventConflict",
      description:
        "Why the event could not be drafted, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{type: :string, description: "Why, in words."},
            reason: %Schema{
              type: :string,
              enum: ["no_forum_channel"],
              description:
                "no_forum_channel: the Discord server has no forum channel yet, so an event drafted there could never be published: a Discord server admin must run /setup there first."
            }
          },
          required: [:detail, :reason],
          additionalProperties: false
        }
      },
      required: [:errors],
      additionalProperties: false
    },
    struct?: false,
    derive?: false
  )
end

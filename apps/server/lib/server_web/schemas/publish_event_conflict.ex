defmodule ServerWeb.Schemas.PublishEventConflict do
  @moduledoc false

  require OpenApiSpex

  alias OpenApiSpex.Schema

  # publishEvent's 409 only: the ErrorResponse's shape, plus a reason a
  # client tells the two conflicts apart by. Every other operation keeps
  # the ErrorResponse as it is.
  OpenApiSpex.schema(
    %{
      title: "PublishEventConflict",
      description:
        "Why the event could not be published, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      type: :object,
      properties: %{
        errors: %Schema{
          type: :object,
          properties: %{
            detail: %Schema{type: :string, description: "Why, in words."},
            reason: %Schema{
              type: :string,
              enum: ["not_a_draft", "no_forum_channel"],
              description:
                "not_a_draft: the event is already published, or cancelled; read it to show it as it is. no_forum_channel: the event's Discord server has no forum channel yet, so a server admin must run /setup there first; the event stays a draft."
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

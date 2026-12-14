defmodule ServerWeb.Schemas.PublishEventConflict do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.ReasonedError

  # publishEvent's 409 only: the ErrorResponse's shape, plus a reason a
  # client tells the conflicts apart by. Every other operation keeps
  # the ErrorResponse as it is.
  OpenApiSpex.schema(
    ReasonedError.schema(
      "PublishEventConflict",
      "Why the event could not be published, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      ["not_a_draft", "start_passed", "no_forum_channel"],
      "not_a_draft: the event is already published, or cancelled; read it to show it as it is. start_passed: the draft's start has passed, as drafting refuses such a start; the event stays a draft, and its start cannot be changed yet. no_forum_channel: the event's Discord server has no forum channel yet, so a Discord server admin must run /setup there first; the event stays a draft."
    ),
    struct?: false,
    derive?: false
  )
end

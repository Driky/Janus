defmodule ServerWeb.Schemas.DraftEventConflict do
  @moduledoc false

  require OpenApiSpex

  alias ServerWeb.Schemas.ReasonedError

  # draftEvent's 409 only: the ErrorResponse's shape, plus a reason a
  # client tells the conflict apart by, as publishEvent's 409 has.
  OpenApiSpex.schema(
    ReasonedError.schema(
      "DraftEventConflict",
      "Why the event could not be drafted, nothing being recorded: the ErrorResponse's shape, with a machine-readable reason.",
      ["no_forum_channel"],
      "no_forum_channel: the Discord server has no forum channel yet, so an event drafted there could never be published: a Discord server admin must run /setup there first."
    ),
    struct?: false,
    derive?: false
  )
end

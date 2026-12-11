defmodule Bot.Discord.Application do
  @moduledoc """
  The Discord context's application layer: the use cases that turn a
  Discord interaction into a command for the server. It may use the domain
  layer only; see `Bot.Discord`.
  """

  use Boundary,
    type: :strict,
    deps: [Bot.Discord.Domain],
    exports: [
      AskToConfirm,
      ConfirmServer,
      DraftEvent,
      DrawEventPost,
      EventPostServer,
      FollowEventPost,
      FollowServer,
      ForumPosts,
      Forums,
      PingServer,
      PostStartHere,
      ReadEvent,
      ReadPersonalEventView,
      ResolveActingPerson,
      Server,
      SetUpForum,
      UpdateStatusCard
    ]
end

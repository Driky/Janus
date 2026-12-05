defmodule Server.DiscordIntegration do
  @moduledoc """
  The Discord Integration bounded context, on the server's side: what the
  bot needs remembered about each Discord server, since the bot holds no
  state of its own. Its Server settings aggregate says, for each Discord
  server, which forum channel the bot posts events in.

  This module is the context's public API, the one the web layer calls. Its
  layers are the sub-boundaries `Server.DiscordIntegration.Domain`,
  `Server.DiscordIntegration.Application` and
  `Server.DiscordIntegration.Infrastructure` (see `Server.Layer`). Its
  tables live in the Postgres schema `discord_integration`.
  """

  use Boundary, deps: [Server.Repo], exports: []
end

defmodule Bot.DiscordSetup do
  @moduledoc """
  The developer tool behind `mix discord.setup`: it asks for the bot token,
  checks it with Discord, picks the test guild and writes both to
  `apps/bot/.env`.

  It is not part of the bot. It lives in `dev/`, which compiles in dev and
  test only (see `mix.exs`), so the release holds none of it. It is a
  boundary of its own that uses no other part of the bot.
  """

  use Boundary, deps: [], exports: []
end

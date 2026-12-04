defmodule Bot.Discord do
  @moduledoc """
  The Discord Integration bounded context: the anti-corruption layer that
  turns Discord interactions into commands for the server and the server's
  events into Discord messages. No Discord type crosses inward.

  `Bot.Discord` is a boundary (see the `boundary` library) with one
  sub-boundary per layer, the same layering as each context of the server:

  - `Bot.Discord.Domain` lists no dependencies: not the other layers, not a
    library outside Elixir's standard library.
  - `Bot.Discord.Application` may use `Domain` only.
  - `Bot.Discord.Infrastructure` may use `Domain` and `Application`, and
    libraries such as Nostrum.

  A wrong-way call fails `mix compile`. This module is the context's public
  API: the composition root (`Bot.Application`) may use it and whatever it
  exports, nothing else.
  """

  use Boundary, deps: [], exports: []
end

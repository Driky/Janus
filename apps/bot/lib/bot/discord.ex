defmodule Bot.Discord do
  @moduledoc """
  The Discord Integration bounded context: the anti-corruption layer that
  turns Discord interactions into domain commands for the server and the
  server's domain events into Discord messages. No Discord type crosses inward.

  `Bot.Discord` is a boundary (see the `boundary` library) with one
  sub-boundary per layer, the same layering as each context of the server:

  - `Bot.Discord.Domain` lists no dependencies: not the other layers, not a
    library outside Elixir's standard library.
  - `Bot.Discord.Application` may use `Domain` only.
  - `Bot.Discord.Infrastructure` may use `Domain` and `Application`, and
    libraries such as Nostrum.

  A wrong-way call fails `mix compile`. This module is the context's public
  API: the composition root (`Bot.Application`) may call it and whatever it
  exports, nothing else. The composition root may also name the context's
  processes in its supervision tree, such as
  `Bot.Discord.Infrastructure.Consumer`, without the context exporting them:
  wiring infrastructure is its job. boundary allows this because it checks
  calls, not module names used as values (its `aliases` check is off); keep
  such references to the composition root.
  """

  use Boundary, deps: [], exports: []
end

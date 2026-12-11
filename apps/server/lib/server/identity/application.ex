defmodule Server.Identity.Application do
  @moduledoc """
  The Identity context's application layer: its use cases. It may use the
  domain layer only; see `Server.Layer`.
  """

  use Server.Layer,
    layer: :application,
    exports: [
      DiscordAccountOfPerson,
      PersonExists,
      PersonIdForDiscordUser,
      PersonsById,
      RememberTimeZone,
      ResolveDiscordPerson,
      TimeZoneForDiscordUser
    ]
end

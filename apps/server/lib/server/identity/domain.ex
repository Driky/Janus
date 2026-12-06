defmodule Server.Identity.Domain do
  @moduledoc """
  The Identity context's domain layer: the Person aggregate and its value
  objects. It uses nothing outside itself; see `Server.Layer`.
  """

  use Server.Layer,
    layer: :domain,
    exports: [
      Actor,
      DiscordAccount,
      DiscordServerId,
      DiscordUserId,
      DisplayName,
      Person,
      PersonId,
      PersonRepository,
      RoleCheck,
      TimeZone
    ]
end

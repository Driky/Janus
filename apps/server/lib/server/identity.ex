defmodule Server.Identity do
  @moduledoc """
  The Identity and Access bounded context: who a person is, independent of
  Discord, and the identities linked to them. Every other context asks it
  who is acting.

  This module is the context's public API, the one the web layer calls. Its
  layers are the sub-boundaries `Server.Identity.Domain`,
  `Server.Identity.Application` and `Server.Identity.Infrastructure` (see
  `Server.Layer`). Its tables live in the Postgres schema `identity`.
  """

  use Boundary, deps: [Server.Repo], exports: []
end

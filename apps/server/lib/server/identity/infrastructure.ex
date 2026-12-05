defmodule Server.Identity.Infrastructure do
  @moduledoc """
  The Identity context's infrastructure layer: the repository over Postgres
  and the generation of new IDs. It may use the domain and application
  layers and the context's deps; see `Server.Layer`.
  """

  use Server.Layer, layer: :infrastructure, exports: [EctoPersonRepository]
end

defmodule ServerWeb.Schemas.RosterChanged do
  @moduledoc false

  require OpenApiSpex

  OpenApiSpex.schema(%{title: "RosterChanged", type: :object}, struct?: false, derive?: false)
end

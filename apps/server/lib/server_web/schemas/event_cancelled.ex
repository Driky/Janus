defmodule ServerWeb.Schemas.EventCancelled do
  @moduledoc false

  require OpenApiSpex

  OpenApiSpex.schema(%{title: "EventCancelled", type: :object}, struct?: false, derive?: false)
end

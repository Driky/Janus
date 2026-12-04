defmodule ServerWeb.ApiSpec.Encoder do
  @moduledoc """
  Encodes an OpenAPI document as the JSON committed in `api/openapi.json`.
  """

  alias OpenApiSpex.OpenApi

  @doc """
  Encodes an `OpenApiSpex.OpenApi` struct, or a plain map, as indented JSON
  ending with a newline.
  """
  @spec encode!(OpenApi.t() | map()) :: String.t()
  def encode!(document) do
    document
    |> OpenApi.to_map()
    |> Jason.encode!(pretty: true)
    |> Kernel.<>("\n")
  end
end

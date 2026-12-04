defmodule ServerWeb.ApiSpec.Encoder do
  @moduledoc """
  Encodes an OpenAPI document as the JSON committed in `api/openapi.json`.

  The output is deterministic, so regenerating an unchanged spec leaves the
  file byte for byte the same: keys are sorted at every level, the JSON is
  indented, and it ends with a newline. Erlang iterates maps of more than 32
  keys in hash order, so sorting cannot be left to the map itself.
  """

  alias OpenApiSpex.OpenApi

  @doc """
  Encodes an `OpenApiSpex.OpenApi` struct, or a plain map, as indented JSON
  with sorted keys, ending with a newline.
  """
  @spec encode!(OpenApi.t() | map()) :: String.t()
  def encode!(document) do
    document
    |> OpenApi.to_map()
    |> sort_keys()
    |> Jason.encode!(pretty: true)
    |> Kernel.<>("\n")
  end

  defp sort_keys(map) when is_map(map) do
    map
    |> Enum.sort_by(fn {key, _value} -> key end)
    |> Enum.map(fn {key, value} -> {key, sort_keys(value)} end)
    |> Jason.OrderedObject.new()
  end

  defp sort_keys(list) when is_list(list), do: Enum.map(list, &sort_keys/1)
  defp sort_keys(value), do: value
end

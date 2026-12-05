defmodule Janus.Client.Redaction do
  @moduledoc """
  Replaces every copy of a secret, such as the API token, in a term the
  transport hands back in an error's `details`, which go to the caller's
  logs. It walks strings, lists, tuples and maps, structs such as an
  exception included.
  """

  @replacement "[REDACTED]"

  @doc """
  Returns `term` with every copy of `secret` in it replaced by `"[REDACTED]"`.
  """
  @spec redact(term(), String.t()) :: term()
  def redact(binary, secret) when is_binary(binary),
    do: String.replace(binary, secret, @replacement)

  def redact([head | tail], secret), do: [redact(head, secret) | redact(tail, secret)]

  def redact(tuple, secret) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> redact(secret) |> List.to_tuple()

  # Structs included, such as an exception: their keys stay as they are.
  def redact(map, secret) when is_map(map),
    do: :maps.map(fn _key, value -> redact(value, secret) end, map)

  def redact(other, _secret), do: other
end

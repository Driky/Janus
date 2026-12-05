defmodule Janus.Client.Redaction do
  @moduledoc """
  Replaces every copy of a secret, such as the API token, in a term the
  transport hands back in an error's `details`, which go to the caller's
  logs. It walks strings, lists, tuples and maps, structs such as an
  exception included.

  A copy is the secret as it is, or as `inspect/2` writes it inside a
  string, escaped: a crash report is text built by inspecting the terms it
  prints, and the token shape rule allows the `"` and `\\` that inspect
  escapes.
  """

  @replacement "[REDACTED]"

  @doc """
  Returns `term` with every copy of `secret` in it replaced by `"[REDACTED]"`.
  """
  @spec redact(term(), String.t()) :: term()
  def redact(term, secret), do: replace(term, copies(secret))

  # The inspected string without its surrounding quotes.
  defp copies(secret) do
    escaped = secret |> inspect(printable_limit: :infinity) |> String.slice(1..-2//1)
    Enum.uniq([secret, escaped])
  end

  defp replace(binary, copies) when is_binary(binary),
    do: String.replace(binary, copies, @replacement)

  defp replace([head | tail], copies), do: [replace(head, copies) | replace(tail, copies)]

  defp replace(tuple, copies) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> replace(copies) |> List.to_tuple()

  # Structs included, such as an exception: their keys stay as they are.
  defp replace(map, copies) when is_map(map),
    do: :maps.map(fn _key, value -> replace(value, copies) end, map)

  defp replace(other, _copies), do: other
end

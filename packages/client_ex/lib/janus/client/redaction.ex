defmodule Janus.Client.Redaction do
  @moduledoc """
  Replaces every copy of a secret, such as the API token, in a term the
  transport hands back in an error's `details`, which go to the caller's
  logs. It walks strings, lists, tuples and maps, keys included, and
  structs such as an exception.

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

  # A struct, such as an exception, keeps its keys, the atoms that name its
  # fields.
  defp replace(%_{} = struct, copies),
    do: :maps.map(fn _key, value -> replace(value, copies) end, struct)

  defp replace(map, copies) when is_map(map),
    do: Map.new(map, fn {key, value} -> {replace(key, copies), replace(value, copies)} end)

  defp replace(other, _copies), do: other
end

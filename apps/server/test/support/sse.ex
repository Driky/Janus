defmodule ServerWeb.Sse do
  @moduledoc """
  Reads a `text/event-stream` body the way an SSE client does, for the tests
  of the domain event stream: messages end with a blank line, each line is
  a `field: value` pair, and a line starting with a colon is a comment.
  """

  # Test support, so its checks are off like the case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @typedoc """
  One message: its fields by name (`"id"`, `"data"`, `"retry"`), and
  `"comment"` for a comment line.
  """
  @type message :: %{String.t() => String.t()}

  @doc """
  Splits `buffer` into the complete messages it holds and the rest, which
  waits for more data.
  """
  @spec parse(String.t()) :: {[message()], String.t()}
  def parse(buffer) do
    {complete, [rest]} = buffer |> String.split("\n\n") |> Enum.split(-1)
    {Enum.map(complete, &message/1), rest}
  end

  defp message(block) do
    block
    |> String.split("\n")
    |> Map.new(fn
      ":" <> comment -> {"comment", String.trim_leading(comment)}
      line -> line |> String.split(":", parts: 2) |> field()
    end)
  end

  defp field([name, " " <> value]), do: {name, value}
  defp field([name, value]), do: {name, value}
  defp field([name]), do: {name, ""}
end

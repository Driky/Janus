defmodule Bot.Discord.Infrastructure.ServerSentEvents do
  @moduledoc """
  Parses a `text/event-stream` body, as the server's event stream sends it.
  """

  @opaque t :: %__MODULE__{}

  defstruct []

  @typedoc "What a parsed stream holds: a message, with its `id` and `data`."
  @type item :: {:message, String.t() | nil, String.t() | nil}

  @doc "A parser at the start of a stream."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc "Parses `chunk`, returning the items it completes and the parser for the next chunk."
  @spec parse(t(), binary()) :: {[item()], t()}
  def parse(%__MODULE__{} = parser, chunk) do
    items =
      chunk
      |> String.split("\n\n", trim: true)
      |> Enum.map(&message/1)

    {items, parser}
  end

  defp message(block) do
    fields =
      block
      |> String.split("\n")
      |> Map.new(fn line ->
        [name, value] = String.split(line, ": ", parts: 2)
        {name, value}
      end)

    {:message, fields["id"], fields["data"]}
  end
end

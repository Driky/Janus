defmodule Bot.Discord.Infrastructure.ServerSentEvents do
  @moduledoc """
  Parses a `text/event-stream` body, as the server's event stream sends it.
  Bytes arrive in whatever chunks the connection makes, so the parser
  keeps an incomplete line, and the fields of an incomplete message, for
  the next chunk.
  """

  @opaque t :: %__MODULE__{
            buffer: binary(),
            after_cr: boolean(),
            id: String.t() | nil,
            data: [String.t()] | nil
          }

  # `after_cr` says the last chunk ended a line with a carriage return, so
  # a line feed that starts the next one completes that line end.
  defstruct buffer: "", after_cr: false, id: nil, data: nil

  # A line ends with a carriage return and line feed pair, a line feed, or a
  # carriage return alone.
  @line_end ~r/\r\n|\n|\r/

  @typedoc """
  What a parsed stream holds: a message, with its `id` and `data`, or the
  reconnection time a `retry` field sets, in milliseconds.
  """
  @type item :: {:message, String.t() | nil, String.t() | nil} | {:retry, non_neg_integer()}

  @doc "A parser at the start of a stream."
  @spec new() :: t()
  def new, do: %__MODULE__{}

  @doc "Parses `chunk`, returning the items it completes and the parser for the next chunk."
  @spec parse(t(), binary()) :: {[item()], t()}
  def parse(%__MODULE__{} = parser, ""), do: {[], parser}

  def parse(%__MODULE__{} = parser, chunk) do
    input = parser.buffer <> skip_line_feed(parser.after_cr, chunk)
    {lines, [rest]} = input |> String.split(@line_end) |> Enum.split(-1)
    {items, parser} = Enum.flat_map_reduce(lines, parser, &line/2)
    {items, %{parser | buffer: rest, after_cr: String.ends_with?(input, "\r")}}
  end

  defp skip_line_feed(true = _after_cr, "\n" <> chunk), do: chunk
  defp skip_line_feed(_after_cr, chunk), do: chunk

  defp line("", %__MODULE__{id: nil, data: nil} = parser), do: {[], parser}

  defp line("", parser) do
    data = if parser.data, do: parser.data |> Enum.reverse() |> Enum.join("\n")
    {[{:message, parser.id, data}], %{parser | id: nil, data: nil}}
  end

  # A comment, such as the server's keep-alive.
  defp line(":" <> _comment, parser), do: {[], parser}

  defp line(line, parser) do
    case String.split(line, ":", parts: 2) do
      [name, " " <> value] -> field(name, value, parser)
      [name, value] -> field(name, value, parser)
      [name] -> field(name, "", parser)
    end
  end

  # The SSE spec ignores an id that holds a NUL character.
  defp field("id", value, parser) do
    if String.contains?(value, <<0>>),
      do: {[], parser},
      else: {[], %{parser | id: value}}
  end

  defp field("data", value, parser), do: {[], %{parser | data: [value | parser.data || []]}}
  # The SSE spec ignores a retry field that is not only ASCII digits.
  defp field("retry", value, parser) do
    if value =~ ~r/\A[0-9]+\z/,
      do: {[{:retry, String.to_integer(value)}], parser},
      else: {[], parser}
  end

  # The event field included: the envelope's type tells events apart.
  defp field(_name, _value, parser), do: {[], parser}
end

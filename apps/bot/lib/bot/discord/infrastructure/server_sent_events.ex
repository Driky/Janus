defmodule Bot.Discord.Infrastructure.ServerSentEvents do
  @moduledoc """
  Parses a `text/event-stream` body, as the server's domain event stream
  (`GET /api/domain-events`) sends it, following the parsing rules of the
  HTML standard's server-sent events. It is pure: the caller feeds it the
  body's chunks and keeps the parser between them.

  Bytes arrive in whatever chunks the connection makes, so the parser keeps
  an incomplete line, and the fields of an incomplete message, for the next
  chunk; a message incomplete when the stream ends is never returned. What
  waits for the next chunk, the incomplete line and the data of the
  incomplete message, is bounded by `new/1`'s `max_pending_bytes`: past it,
  `parse/2` fails rather than cut a message short. Each chunk is scanned
  only for its own line ends.

  - A UTF-8 byte order mark at the start of the stream is skipped, even
    when it is split between the first chunks.
  - A line ends with a carriage return and line feed pair, a line feed or a
    carriage return, including a pair split between two chunks.
  - A line that starts with a colon is a comment, such as the server's
    `: keep-alive`. It is returned at once as `:comment`, without its text,
    so the caller knows the connection delivered something, and it changes
    nothing of the message being read.
  - A field's name runs up to the first colon, and its value follows, less
    one leading space; a line without a colon is a field with an empty
    value.
  - `data` adds a line to the message's data, joined with line feeds.
  - `id` sets the message's ID, unless it holds a NUL character.
  - `retry`, when only ASCII digits, is returned at once as `{:retry, ms}`.
  - `event` sets the message's type. The server sends one with a replay of
    a parked stream message only (`event: replay`); its other messages have
    none, and the envelope's type tells its domain events apart.
  - Any other field is ignored.
  - A blank line ends the message: it is returned as
    `{:message, event, id, data}` when it had an `id` or a `data` field,
    where any of the three is `nil` when the message had none. Unlike a
    browser's `EventSource`, which keeps the last ID for the messages
    without one, an `id` of `nil` means this message carried none, so the
    caller moves its position only on a message that names one. A message
    with an ID and no data is how the server moves the client past rows it
    skipped.
  """

  @opaque t :: %__MODULE__{
            max_pending_bytes: pos_integer(),
            buffer: binary(),
            after_cr: boolean(),
            at_start: boolean(),
            event: String.t() | nil,
            id: String.t() | nil,
            data: [String.t()] | nil,
            data_bytes: non_neg_integer()
          }

  # `after_cr` says the last chunk ended a line with a carriage return, so
  # a line feed that starts the next one completes that line end.
  # `at_start` says no byte of the stream was read yet, so a byte order
  # mark may still come.
  # `max_pending_bytes` bounds what waits for the next chunk: the
  # incomplete line, and the data of the incomplete message, whose size,
  # line feeds included, `data_bytes` keeps.
  defstruct max_pending_bytes: nil,
            buffer: "",
            after_cr: false,
            at_start: true,
            event: nil,
            id: nil,
            data: nil,
            data_bytes: 0

  @byte_order_mark <<0xEF, 0xBB, 0xBF>>

  # A line ends with a carriage return and line feed pair, a line feed, or a
  # carriage return alone.
  @line_end ~r/\r\n|\n|\r/

  @typedoc """
  What a parsed stream holds: a message, with its `id` and `data`, the
  reconnection time a `retry` field sets, in milliseconds, or a comment.
  """
  @type item ::
          {:message, String.t() | nil, String.t() | nil, String.t() | nil}
          | {:retry, non_neg_integer()}
          | :comment

  @default_max_pending_bytes 1_048_576

  @doc """
  A parser at the start of a stream, which holds at most `max_pending_bytes`
  of an incomplete line for the next chunk (1 MiB unless given).
  """
  @spec new(pos_integer()) :: t()
  def new(max_pending_bytes \\ @default_max_pending_bytes),
    do: %__MODULE__{max_pending_bytes: max_pending_bytes}

  @doc """
  Parses `chunk`, returning the items it completes and the parser for the
  next chunk, or `{:error, :too_large}` once what waits for the next chunk
  passes the parser's `max_pending_bytes`: the stream cannot be read on
  without cutting a message short.
  """
  @spec parse(t(), binary()) :: {[item()], t()} | {:error, :too_large}
  def parse(%__MODULE__{} = parser, ""), do: {[], parser}

  # Until the stream's first bytes rule out a byte order mark, they wait
  # in the buffer.
  def parse(%__MODULE__{at_start: true} = parser, chunk) do
    start = parser.buffer <> chunk

    if byte_size(start) < byte_size(@byte_order_mark) and
         String.starts_with?(@byte_order_mark, start),
       do: {[], %{parser | buffer: start}},
       else: parse(%{parser | at_start: false, buffer: ""}, skip_byte_order_mark(start))
  end

  def parse(%__MODULE__{} = parser, chunk) do
    chunk = skip_line_feed(parser.after_cr, chunk)
    {lines, [incomplete]} = chunk |> String.split(@line_end) |> Enum.split(-1)
    {lines, rest} = complete_pending(parser.buffer, lines, incomplete)
    {items, parser} = Enum.flat_map_reduce(lines, parser, &line/2)

    if byte_size(rest) + parser.data_bytes > parser.max_pending_bytes,
      do: {:error, :too_large},
      else: {items, %{parser | buffer: rest, after_cr: String.ends_with?(chunk, "\r")}}
  end

  # The pending line holds no line end, so only the new chunk is scanned
  # for one: the chunk's first line, if the chunk ends it, completes the
  # pending line, and otherwise the whole chunk adds to it.
  defp complete_pending(pending, [] = _lines, incomplete), do: {[], pending <> incomplete}

  defp complete_pending(pending, [first | lines], incomplete),
    do: {[pending <> first | lines], incomplete}

  defp skip_byte_order_mark(@byte_order_mark <> chunk), do: chunk
  defp skip_byte_order_mark(chunk), do: chunk

  defp skip_line_feed(true = _after_cr, "\n" <> chunk), do: chunk
  defp skip_line_feed(_after_cr, chunk), do: chunk

  defp line("", %__MODULE__{id: nil, data: nil} = parser), do: {[], %{parser | event: nil}}

  defp line("", parser) do
    data = if parser.data, do: parser.data |> Enum.reverse() |> Enum.join("\n")

    {[{:message, parser.event, parser.id, data}],
     %{parser | event: nil, id: nil, data: nil, data_bytes: 0}}
  end

  # A comment, such as the server's keep-alive.
  defp line(":" <> _comment, parser), do: {[:comment], parser}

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

  defp field("data", value, parser) do
    data_bytes = parser.data_bytes + byte_size(value) + 1
    {[], %{parser | data: [value | parser.data || []], data_bytes: data_bytes}}
  end

  # The SSE spec ignores a retry field that is not only ASCII digits.
  defp field("retry", value, parser) do
    if value =~ ~r/\A[0-9]+\z/,
      do: {[{:retry, String.to_integer(value)}], parser},
      else: {[], parser}
  end

  defp field("event", value, parser), do: {[], %{parser | event: value}}

  defp field(_name, _value, parser), do: {[], parser}
end

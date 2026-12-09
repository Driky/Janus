defmodule Bot.Discord.Infrastructure.ServerSentEventsTest do
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Bot.Discord.Infrastructure.ServerSentEvents

  test "parses a message's id and data" do
    stream = "id: 1\ndata: {\"type\":\"RosterChanged\"}\n\n"
    expected = [{:message, nil, "1", ~s({"type":"RosterChanged"})}]

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == expected
  end

  test "joins the lines of a multi-line data with line feeds" do
    stream = "id: 3\ndata: first\ndata: second\n\n"
    expected = [{:message, nil, "3", "first\nsecond"}]

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == expected
  end

  for {label, line_end} <- [{"carriage return and line feed", "\r\n"}, {"carriage return", "\r"}] do
    test "parses lines that end with a #{label}" do
      line_end = unquote(line_end)
      stream = "id: 5" <> line_end <> "data: {}" <> line_end <> line_end
      expected = [{:message, nil, "5", "{}"}]

      {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

      assert items == expected
    end
  end

  # A carriage return at the end of a chunk may be the first half of a
  # carriage return and line feed pair: the line feed that starts the next
  # chunk ends no second line.
  test "reads a carriage return and line feed split between two chunks as one line end" do
    first_chunk = "id: 5\r"
    second_chunk = "\ndata: {}\r\n\r\n"
    expected = [{:message, nil, "5", "{}"}]

    {first_items, parser} = ServerSentEvents.parse(ServerSentEvents.new(), first_chunk)
    {second_items, _parser} = ServerSentEvents.parse(parser, second_chunk)

    assert first_items ++ second_items == expected
  end

  # Mint can hand over a chunk with no bytes; it must not forget the
  # carriage return that ended the chunk before it.
  test "keeps a pending carriage return across an empty chunk" do
    chunks = ["id: 5\r", "", "\ndata: {}\n\n"]
    expected = [{:message, nil, "5", "{}"}]

    {items, _parser} =
      Enum.flat_map_reduce(chunks, ServerSentEvents.new(), &ServerSentEvents.parse(&2, &1))

    assert items == expected
  end

  # A keep-alive comment shows the connection works, so the caller learns
  # of it, though it holds nothing.
  test "returns a comment line as a comment, holding nothing of the message" do
    stream = ": keep-alive\nid: 6\ndata: {}\n\n"
    expected = [:comment, {:message, nil, "6", "{}"}]

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == expected
  end

  # The SSE spec lets a stream start with a UTF-8 byte order mark, which is
  # not part of the first field's name.
  test "skips a byte order mark at the start of the stream" do
    byte_order_mark = <<0xEF, 0xBB, 0xBF>>
    stream = byte_order_mark <> "id: 1\ndata: {}\n\n"
    expected = [{:message, nil, "1", "{}"}]

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == expected
  end

  # The connection can cut the stream anywhere, the mark included.
  test "skips a byte order mark split between the first chunks" do
    chunks = [<<0xEF>>, <<0xBB>>, <<0xBF, "id: 1\ndata: {}\n\n">>]
    expected = [{:message, nil, "1", "{}"}]

    {items, _parser} =
      Enum.flat_map_reduce(chunks, ServerSentEvents.new(), &ServerSentEvents.parse(&2, &1))

    assert items == expected
  end

  test "reads the retry field as the reconnection time in milliseconds" do
    stream = "retry: 3000\n\n"
    expected = [{:retry, 3000}]

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == expected
  end

  for value <- ["soon", "-5", "1.5", ""] do
    test "ignores a retry field whose value #{inspect(value)} is not only digits" do
      stream = "retry: #{unquote(value)}\n\n"

      {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

      assert items == []
    end
  end

  test "ignores a field it does not know" do
    stream = "x-unknown: anything\nid: 7\ndata: {}\n\n"
    expected = [{:message, nil, "7", "{}"}]

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == expected
  end

  # The server sends a replay of a parked stream message as event: replay,
  # with no id; its other messages have no event field.
  test "keeps the event field of a message" do
    stream = "event: replay\ndata: {}\n\n"
    expected = [{:message, "replay", nil, "{}"}]

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == expected
  end

  test "reads a line without a colon as a field with an empty value" do
    stream = "id: 8\ndata\n\n"
    expected = [{:message, nil, "8", ""}]

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == expected
  end

  for {label, line, data} <- [
        {"no space", "data:{}", "{}"},
        {"two spaces", "data:  {}", " {}"}
      ] do
    test "strips at most one space after the colon, given #{label}" do
      stream = "id: 9\n#{unquote(line)}\n\n"
      expected = [{:message, nil, "9", unquote(data)}]

      {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

      assert items == expected
    end
  end

  test "ignores an id field that holds a NUL character" do
    stream = "id: 1\u0000 2\ndata: {}\n\n"
    expected = [{:message, nil, nil, "{}"}]

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == expected
  end

  # After rows it skipped, the server sends an id with no data: it carries no
  # domain event, only a position.
  test "returns a message with an id and no data as one without data" do
    stream = "id: 12\n\n"
    expected = [{:message, nil, "12", nil}]

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == expected
  end

  test "returns nothing for blank lines that hold no field" do
    stream = "\n\n\r\n"

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == []
  end

  test "holds back a message until the blank line that ends it" do
    stream = "id: 13\ndata: {}\n"

    {items, _parser} = ServerSentEvents.parse(ServerSentEvents.new(), stream)

    assert items == []
  end

  # A stream that never ends its line would grow the parser without bound;
  # cutting the line short would hand on a truncated stream message.
  test "fails once an incomplete line passes the size it may hold" do
    max_pending_bytes = 16
    first_chunk = "data: 0123456789"
    second_chunk = "abcdef"

    {[], parser} = ServerSentEvents.parse(ServerSentEvents.new(max_pending_bytes), first_chunk)

    assert ServerSentEvents.parse(parser, second_chunk) == {:error, :too_large}
  end

  # Each line is short, but the message they build never ends.
  test "fails once the data of an incomplete message passes the size it may hold" do
    max_pending_bytes = 16
    first_chunk = "data: 0123456789\n"
    second_chunk = "data: abcdef\n"

    {[], parser} = ServerSentEvents.parse(ServerSentEvents.new(max_pending_bytes), first_chunk)

    assert ServerSentEvents.parse(parser, second_chunk) == {:error, :too_large}
  end

  # Every line end, a comment, a retry and a split CRLF, cut into chunks of
  # any size.
  @mixed_stream "retry: 3000\r\n\r\n: keep-alive\n\nid: 1\rdata: a\rdata: b\r\rid: 2\r\n\r\n"

  property "parses the same items however the stream is cut into chunks" do
    expected = [{:retry, 3000}, :comment, {:message, nil, "1", "a\nb"}, {:message, nil, "2", nil}]

    check all cuts <- list_of(integer(0..byte_size(@mixed_stream))) do
      {items, _parser} =
        @mixed_stream
        |> chunks_at(cuts)
        |> Enum.flat_map_reduce(ServerSentEvents.new(), &ServerSentEvents.parse(&2, &1))

      assert items == expected
    end
  end

  defp chunks_at(stream, cuts) do
    positions = Enum.sort(Enum.uniq([0, byte_size(stream) | cuts]))

    positions
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [from, to] -> binary_part(stream, from, to - from) end)
  end

  # Bytes reach the bot in whatever chunks TCP and the server's writes make,
  # so a line, a field name or a multibyte character can be cut anywhere.
  @split_stream ~s(id: 41\ndata: {"name":"Café"}\n\nid: 42\ndata: {}\n\n)
  @split_expected [{:message, nil, "41", ~s({"name":"Café"})}, {:message, nil, "42", "{}"}]

  for position <- 0..byte_size(@split_stream) do
    test "parses the same messages when the stream is split at byte #{position}" do
      <<first::binary-size(unquote(position)), second::binary>> = @split_stream

      {first_items, parser} = ServerSentEvents.parse(ServerSentEvents.new(), first)
      {second_items, _parser} = ServerSentEvents.parse(parser, second)

      assert first_items ++ second_items == @split_expected
    end
  end
end

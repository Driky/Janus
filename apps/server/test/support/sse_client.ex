defmodule ServerWeb.SseClient do
  @moduledoc """
  A bare HTTP/1.1 client over a real TCP connection, for the tests of the
  domain event stream: `Phoenix.ConnTest` only shows a response once the
  plug returns, and the stream does not return while its client stays.

  It sends one GET request, reads the response head, then decodes the
  chunked body as it arrives and reads it as server-sent events with
  `ServerWeb.Sse`. `close/1` closes the connection, as a client that goes
  away does.
  """

  # Test support, so its checks are off like the case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  import ExUnit.Assertions

  @enforce_keys [:socket]
  defstruct [:socket, :status, headers: [], raw: "", text: ""]

  @type t :: %__MODULE__{
          socket: :gen_tcp.socket(),
          status: pos_integer() | nil,
          headers: [{String.t(), String.t()}],
          raw: binary(),
          text: String.t()
        }

  @doc """
  Sends `GET path` with `headers` to the server on `port` of the loopback
  address, and reads the response head.
  """
  @spec get(:inet.port_number(), String.t(), [{String.t(), String.t()}], timeout()) :: t()
  def get(port, path, headers, timeout) do
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false], timeout)
    header_lines = Enum.map(headers, fn {name, value} -> [name, ": ", value, "\r\n"] end)

    :ok =
      :gen_tcp.send(socket, [
        "GET ",
        path,
        " HTTP/1.1\r\nhost: localhost\r\n",
        header_lines,
        "\r\n"
      ])

    read_head(%__MODULE__{socket: socket}, timeout)
  end

  @doc """
  The next `count` messages that satisfy `keep?`, in order, and the client
  to read the rest with. Fails the test when they do not arrive in time.
  """
  @spec receive_messages(
          t(),
          non_neg_integer(),
          (ServerWeb.Sse.message() -> boolean()),
          timeout()
        ) ::
          {[ServerWeb.Sse.message()], t()}
  def receive_messages(client, count, keep?, timeout),
    do: receive_messages(client, count, keep?, timeout, [])

  @doc "Closes the connection."
  @spec close(t()) :: :ok
  def close(%__MODULE__{socket: socket}), do: :gen_tcp.close(socket)

  defp receive_messages(client, count, keep?, timeout, kept) do
    {messages, text} = ServerWeb.Sse.parse(client.text)
    kept = kept ++ Enum.filter(messages, keep?)
    client = %{client | text: text}

    if length(kept) >= count do
      {Enum.take(kept, count), client}
    else
      receive_messages(read_body(client, timeout), count, keep?, timeout, kept)
    end
  end

  defp read_head(client, timeout) do
    case String.split(client.raw, "\r\n\r\n", parts: 2) do
      [head, body] ->
        ["HTTP/1.1 " <> status_line | header_lines] = String.split(head, "\r\n")
        {status, _reason} = Integer.parse(status_line)

        headers =
          for line <- header_lines do
            [name, value] = String.split(line, ": ", parts: 2)
            {String.downcase(name), value}
          end

        decode_chunks(%{client | status: status, headers: headers, raw: body})

      [_incomplete] ->
        client |> recv(timeout) |> read_head(timeout)
    end
  end

  defp read_body(client, timeout), do: client |> recv(timeout) |> decode_chunks()

  defp recv(client, timeout) do
    assert {:ok, data} = :gen_tcp.recv(client.socket, 0, timeout)
    %{client | raw: client.raw <> data}
  end

  # Moves every complete chunk of the raw body to the decoded text.
  defp decode_chunks(client) do
    with [size_line, rest] <- String.split(client.raw, "\r\n", parts: 2),
         {size, ""} <- Integer.parse(size_line, 16),
         <<chunk::binary-size(^size), "\r\n", rest::binary>> <- rest do
      decode_chunks(%{client | raw: rest, text: client.text <> chunk})
    else
      _incomplete -> client
    end
  end
end

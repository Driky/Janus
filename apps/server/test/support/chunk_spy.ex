defmodule ServerWeb.ChunkSpy do
  @moduledoc """
  A `Plug.Conn` adapter that reports a chunked response to a test process as
  it is sent, which `Phoenix.ConnTest` cannot do: it only shows a response
  once the plug returns, and a domain event stream does not return.

  The test process gets `{:chunk_spy, :headers, status, headers}` when the
  response starts and `{:chunk_spy, :chunk, data}` for each chunk. Once
  `close/1` is called, every write fails with `{:error, :closed}`, as when
  the client has gone.
  """

  # Test support, so its checks are off like the case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  @behaviour Plug.Conn.Adapter

  @enforce_keys [:test_pid, :closed]
  defstruct @enforce_keys

  @type t :: %__MODULE__{test_pid: pid(), closed: :atomics.atomics_ref()}

  @doc "A spy reporting to the calling process, the test."
  @spec new() :: t()
  def new, do: %__MODULE__{test_pid: self(), closed: :atomics.new(1, [])}

  @doc "A GET request to `path` with `req_headers`, owned by the calling process."
  @spec conn(t(), String.t(), Plug.Conn.headers()) :: Plug.Conn.t()
  def conn(%__MODULE__{} = spy, path, req_headers \\ []) do
    %Plug.Conn{
      adapter: {__MODULE__, spy},
      owner: self(),
      method: "GET",
      host: "localhost",
      remote_ip: {127, 0, 0, 1},
      request_path: path,
      path_info: String.split(path, "/", trim: true),
      req_headers: req_headers
    }
  end

  @doc "Makes every later write fail, as when the client has closed the connection."
  @spec close(t()) :: :ok
  def close(%__MODULE__{closed: closed}), do: :atomics.put(closed, 1, 1)

  @impl Plug.Conn.Adapter
  def send_chunked(%__MODULE__{} = spy, status, headers) do
    send(spy.test_pid, {:chunk_spy, :headers, status, headers})
    {:ok, nil, spy}
  end

  @impl Plug.Conn.Adapter
  def chunk(%__MODULE__{} = spy, body) do
    if :atomics.get(spy.closed, 1) == 1 do
      {:error, :closed}
    else
      send(spy.test_pid, {:chunk_spy, :chunk, IO.iodata_to_binary(body)})
      {:ok, nil, spy}
    end
  end

  @impl Plug.Conn.Adapter
  def send_resp(spy, _status, _headers, _body), do: {:ok, nil, spy}

  @impl Plug.Conn.Adapter
  def send_file(spy, _status, _headers, _path, _offset, _length), do: {:ok, nil, spy}

  @impl Plug.Conn.Adapter
  def read_req_body(spy, _opts), do: {:ok, "", spy}

  @impl Plug.Conn.Adapter
  def inform(_spy, _status, _headers), do: :ok

  @impl Plug.Conn.Adapter
  def upgrade(_spy, _protocol, _opts), do: {:error, :not_supported}

  @impl Plug.Conn.Adapter
  def get_peer_data(_spy), do: %{address: {127, 0, 0, 1}, port: 0, ssl_cert: nil}

  @impl Plug.Conn.Adapter
  def get_http_protocol(_spy), do: :"HTTP/1.1"
end

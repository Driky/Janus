defmodule Bot.Test.LogForwarder do
  @moduledoc """
  A `:logger` handler that sends every log line to a test process as
  `{:log, level, message}`, so a test can wait for a line another process
  logs, where `ExUnit.CaptureLog` only reads what was logged once its
  function returns.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc "Forwards every log line to the calling test process until the test ends."
  @spec forward_to_self() :: :ok
  def forward_to_self do
    handler_id = :"log_forwarder_#{System.unique_integer([:positive])}"
    :ok = :logger.add_handler(handler_id, __MODULE__, %{config: %{pid: self()}})
    on_exit(fn -> :logger.remove_handler(handler_id) end)
  end

  @doc false
  @spec log(:logger.log_event(), :logger.handler_config()) :: term()
  def log(%{level: level, msg: msg, meta: meta}, %{config: %{pid: pid}}) do
    send(pid, {:log, level, message(msg, meta)})
  end

  defp message({:string, text}, _meta), do: IO.chardata_to_string(text)

  defp message({:report, report}, meta) do
    case meta do
      %{report_cb: callback} when is_function(callback, 1) ->
        {format, args} = callback.(report)
        format |> :io_lib.format(args) |> IO.chardata_to_string()

      _no_callback ->
        inspect(report)
    end
  end

  defp message({format, args}, _meta),
    do: format |> :io_lib.format(args) |> IO.chardata_to_string()
end

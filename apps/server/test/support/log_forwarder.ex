defmodule Server.Test.LogForwarder do
  @moduledoc """
  A `:logger` handler that sends every log line to a test process as
  `{:log, level, message, pid}`, the pid being the process that logged it,
  so a test can wait for a line another process logs, where
  `ExUnit.CaptureLog` only reads what was logged once its function returns.
  """

  # Test support, so its checks are off like the case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  import ExUnit.Callbacks, only: [on_exit: 1]

  # One handler at a time: the tests that use it are not async.
  @handler_id :server_test_log_forwarder

  @doc """
  Forwards every log line to the calling test process until the test ends.
  Only for tests that are not async: the handler is global.
  """
  @spec forward_to_self() :: :ok
  def forward_to_self do
    :ok = :logger.add_handler(@handler_id, __MODULE__, %{config: %{pid: self()}})
    on_exit(fn -> :logger.remove_handler(@handler_id) end)
  end

  @doc false
  @spec log(:logger.log_event(), :logger.handler_config()) :: term()
  def log(%{level: level, msg: msg, meta: meta}, %{config: %{pid: pid}}) do
    send(pid, {:log, level, message(msg, meta), Map.get(meta, :pid)})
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

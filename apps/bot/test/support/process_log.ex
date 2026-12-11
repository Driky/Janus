defmodule Bot.Test.ProcessLog do
  @moduledoc """
  What some processes log, and nothing else, for async tests.
  `ExUnit.CaptureLog` takes every process's lines, so a test that runs
  alongside others finds their lines in what it captures too: it cannot
  check that a line is absent, or that its log is exactly what it
  expects. Each line carries the pid of the process that logged it, so
  the capture's formatter writes the lines of the processes it is given
  and drops the rest.

  It filters in the formatter, not in a `:logger` handler of its own:
  `:logger` removes a handler by writing back the list of handlers it
  read when asked, so a handler added meanwhile, by another test, is
  dropped from that list, and with it the lines it should capture.
  """

  # Test code, outside the bot's layers, as the server's test support is.
  use Boundary, top_level?: true, check: [in: false, out: false]

  import ExUnit.CaptureLog

  @doc """
  What the processes `pids` logged while `fun` ran, as `with_log_of/2`
  captures it.
  """
  @spec capture_log_of([pid()], (-> term())) :: String.t()
  def capture_log_of(pids, fun) do
    {_result, log} = with_log_of(pids, fun)
    log
  end

  @doc """
  Runs `fun` and returns what it returned with what the processes `pids`
  logged meanwhile, formatted as `ExUnit.CaptureLog.with_log/1` formats
  it, which also keeps every line off the console. A line one of `pids`
  logs is captured once its log call returns, so a test that waits for a
  process to handle a message, with `:sys.get_state/1`, has its lines.
  """
  @spec with_log_of([pid()], (-> result)) :: {result, String.t()} when result: term()
  def with_log_of(pids, fun) do
    {formatter, options} = Logger.default_formatter()
    own_lines = {__MODULE__, %{pids: pids, formatter: formatter, options: options}}
    with_log([formatter: own_lines], fun)
  end

  @doc false
  @spec format(:logger.log_event(), map()) :: IO.chardata()
  def format(%{meta: %{pid: pid}} = event, %{pids: pids, formatter: formatter, options: options}) do
    if pid in pids, do: formatter.format(event, options), else: ""
  end
end

defmodule Server.DomainEventsFixture.ReportReplayFails do
  @moduledoc """
  The parked stream messages as `Server.DomainEvents.ParkedStreamMessages`
  keeps them, except that once the calling process gave `fail_with/1` an
  exception, reporting the outcome of a replay raises it, as a report
  meeting the database away, or a missing table or grant, would.
  """

  # Test support, outside the boundaries, like the other fixtures.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Server.DomainEvents.{ParkedStreamMessages, Position}

  @doc "Makes this process's reports of a replay's outcome raise `exception`."
  @spec fail_with(Exception.t()) :: :ok
  def fail_with(exception) do
    _previous = Process.put({__MODULE__, :exception}, exception)
    :ok
  end

  defdelegate claim_replays(consumer, claimed_at), to: ParkedStreamMessages
  defdelegate give_back_replays(consumer, unsent, claimed_at), to: ParkedStreamMessages

  @spec report_replay(
          String.t(),
          Position.t(),
          pos_integer(),
          ParkedStreamMessages.replay_outcome()
        ) :: :ok | {:error, :stale_replay | :not_replaying}
  def report_replay(consumer, position, replay, outcome) do
    case Process.get({__MODULE__, :exception}) do
      nil -> ParkedStreamMessages.report_replay(consumer, position, replay, outcome)
      exception -> raise exception
    end
  end
end

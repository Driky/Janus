defmodule Server.EventPlanning.PollDeadlineJob do
  @moduledoc """
  Runs the poll deadline job
  (`Server.EventPlanning.Application.CloseDatePollsAtDeadline`) as the
  scheduler does, on the database, at an instant the test says.
  """

  # Test support, so its checks are off like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  alias Server.EventPlanning.Application.CloseDatePollsAtDeadline
  alias Server.EventPlanning.Infrastructure.EctoDatePollRepository
  alias Server.EventPlanning.Infrastructure.EctoEventRepository
  alias Server.EventPlanning.Infrastructure.EctoParticipationRepository

  @doc """
  The outcome of one run of the job at `now`. `options` may name another
  repository of the events (`:events`) or of the date polls (`:polls`),
  such as one another write overtakes, and how many polls a read takes
  (`:batch_size`, 100 by default).
  """
  @spec run_poll_deadline_job(DateTime.t(), keyword()) :: CloseDatePollsAtDeadline.outcome()
  def run_poll_deadline_job(%DateTime{} = now, options \\ []) do
    CloseDatePollsAtDeadline.run(
      Keyword.get(options, :events, EctoEventRepository),
      Keyword.get(options, :polls, EctoDatePollRepository),
      EctoParticipationRepository,
      now,
      Keyword.get(options, :batch_size, 100)
    )
  end
end

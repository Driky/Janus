defmodule Server.EventPlanning.OlderServer do
  @moduledoc """
  What a server older than the check of the poll IDs in
  `c:Server.EventPlanning.Domain.DatePollRepository.open/3` can leave
  stored, while it serves beside this one during a rolling deploy: a poll
  open behind a later one, which closed. This server stores none, so the
  tests of what reads one arrange it here.
  """

  # Test support, outside the layers, like the other case templates.
  use Boundary, top_level?: true, check: [in: false, out: false]

  import Ecto.Query

  alias Server.EventPlanning.Domain.DatePoll
  alias Server.EventPlanning.Infrastructure.DatePollRecord
  alias Server.Repo

  @doc """
  Leaves `poll` open, as if its opening had waited while the later polls
  of its event, all closed by now, were opened with later IDs and closed.
  """
  @spec leave_open!(DatePoll.t()) :: :ok
  def leave_open!(%DatePoll{id: poll_id}) do
    {1, nil} =
      Repo.update_all(
        from(record in DatePollRecord,
          where: record.id == ^poll_id.value and record.status == :closed
        ),
        set: [status: :open, closed_reason: nil]
      )

    :ok
  end
end

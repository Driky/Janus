defmodule ServerWeb.DatePollBody do
  @moduledoc """
  The `DatePoll` of the API spec, a contract of its own, mapped field by
  field from the domain's date poll, for every operation that answers
  one.

  So far a poll is only opened and read: nobody votes yet, so every date
  option's tally is 0, nothing leads, and the poll holds no ballot, the
  reader's included.
  """

  alias Server.EventPlanning.Domain.DatePoll

  @doc "The `DatePoll` body of `poll`."
  @spec date_poll(DatePoll.t()) :: map()
  def date_poll(%DatePoll{} = poll) do
    %{
      id: poll.id.value,
      status: Atom.to_string(poll.status),
      closed_reason: name(poll.closed_reason),
      opened_at: DateTime.to_iso8601(poll.opened_at),
      deadline_at: DateTime.to_iso8601(poll.deadline_at),
      duration_minutes: poll.duration.minutes,
      time_zone: poll.time_zone.name,
      bump_every_day: poll.bump_every_day,
      chosen_option_id: poll.chosen_option_id && poll.chosen_option_id.value,
      options: Enum.map(poll.options, &option/1),
      leader: %{kind: "none"},
      ballots: [],
      own_ballot: nil
    }
  end

  defp option(option) do
    %{
      id: option.id.value,
      starts_at: DateTime.to_iso8601(option.starts_at),
      yes_count: 0,
      if_needed_count: 0
    }
  end

  defp name(nil), do: nil
  defp name(closed_reason), do: Atom.to_string(closed_reason)
end

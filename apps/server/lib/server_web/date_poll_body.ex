defmodule ServerWeb.DatePollBody do
  @moduledoc """
  The `DatePoll` of the API spec, a contract of its own, mapped field by
  field from a date poll as one reader reads it
  (`Server.EventPlanning.Application.DatePollView`), for every operation
  that answers one: each date option with its tally, what leads, every
  ballot with whether the tally counts it, and the reader's own.
  """

  alias Server.EventPlanning.Application.DatePollView
  alias Server.EventPlanning.Domain.Ballot
  alias Server.EventPlanning.Domain.DatePoll

  @doc "The `DatePoll` body of `view`."
  @spec date_poll(DatePollView.t()) :: map()
  def date_poll(%DatePollView{poll: %DatePoll{} = poll} = view) do
    %{
      id: poll.id.value,
      status: Atom.to_string(poll.status),
      closed_reason: name(poll.closed_reason),
      opened_at: DateTime.to_iso8601(poll.opened_at),
      deadline_at: DateTime.to_iso8601(poll.deadline_at),
      duration_minutes: poll.duration.minutes,
      time_zone: poll.time_zone.name,
      bump_every_day: poll.bump_every_day,
      auto_accept: poll.auto_accept,
      chosen_option_id: poll.chosen_option_id && poll.chosen_option_id.value,
      options: Enum.zip_with(poll.options, view.tally.options, &option/2),
      leader: leader(view.tally.leader),
      ballots: Enum.map(poll.ballots, &ballot(view, &1)),
      own_ballot: view.own_ballot && ballot(view, view.own_ballot)
    }
  end

  defp option(option, %{option_id: option_id} = count) when option_id == option.id do
    %{
      id: option.id.value,
      starts_at: DateTime.to_iso8601(option.starts_at),
      yes_count: count.yes,
      if_needed_count: count.if_needed
    }
  end

  defp leader(:none), do: %{kind: "none"}
  defp leader({:clear_leader, option_id}), do: %{kind: "clear_leader", option_id: option_id.value}

  defp leader({:tie, option_ids}),
    do: %{kind: "tie", option_ids: Enum.map(option_ids, & &1.value)}

  defp ballot(view, %Ballot{} = ballot) do
    %{
      person_id: ballot.person_id.value,
      counted: DatePollView.counted?(view, ballot),
      answers:
        for {option_id, answer} <- ballot.answers do
          %{option_id: option_id.value, answer: Atom.to_string(answer)}
        end
    }
  end

  defp name(nil), do: nil
  defp name(closed_reason), do: Atom.to_string(closed_reason)
end

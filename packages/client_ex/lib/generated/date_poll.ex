defmodule Janus.Client.DatePoll do
  @moduledoc """
  Provides struct and type for a DatePoll
  """

  @type t :: %__MODULE__{
          auto_accept: boolean | nil,
          ballots: [Janus.Client.DatePollBallot.t()],
          bump_every_day: boolean,
          chosen_option_id: String.t() | nil,
          closed_reason: String.t() | nil,
          deadline_at: DateTime.t(),
          duration_minutes: integer,
          id: String.t(),
          leader:
            Janus.Client.DatePollClearLeader.t()
            | Janus.Client.DatePollNoLeader.t()
            | Janus.Client.DatePollTie.t(),
          opened_at: DateTime.t(),
          options: [Janus.Client.DatePollOption.t()],
          own_ballot: Janus.Client.DatePollBallot.t() | nil,
          status: String.t(),
          time_zone: String.t()
        }

  defstruct [
    :auto_accept,
    :ballots,
    :bump_every_day,
    :chosen_option_id,
    :closed_reason,
    :deadline_at,
    :duration_minutes,
    :id,
    :leader,
    :opened_at,
    :options,
    :own_ballot,
    :status,
    :time_zone
  ]

  @doc false
  @spec __fields__(atom) :: keyword
  def __fields__(type \\ :t)

  def __fields__(:t) do
    [
      auto_accept: :boolean,
      ballots: [{Janus.Client.DatePollBallot, :t}],
      bump_every_day: :boolean,
      chosen_option_id: {:union, [{:string, "uuid"}, :null]},
      closed_reason:
        {:union, [{:enum, ["deadline", "organizer", "pick", "set_date", "cancel", nil]}, :null]},
      deadline_at: {:string, "date-time"},
      duration_minutes: :integer,
      id: {:string, "uuid"},
      leader:
        {:union,
         [
           {Janus.Client.DatePollClearLeader, :t},
           {Janus.Client.DatePollNoLeader, :t},
           {Janus.Client.DatePollTie, :t}
         ]},
      opened_at: {:string, "date-time"},
      options: [{Janus.Client.DatePollOption, :t}],
      own_ballot: {:union, [{Janus.Client.DatePollBallot, :t}, :null]},
      status: {:enum, ["open", "closed"]},
      time_zone: :string
    ]
  end

  @doc false
  @spec __required__(atom) :: [atom]
  def __required__(type \\ :t)

  def __required__(:t) do
    [
      :ballots,
      :bump_every_day,
      :chosen_option_id,
      :closed_reason,
      :deadline_at,
      :duration_minutes,
      :id,
      :leader,
      :opened_at,
      :options,
      :own_ballot,
      :status,
      :time_zone
    ]
  end
end

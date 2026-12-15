defmodule Bot.Discord.Domain.DateOptionPicker do
  @moduledoc """
  How a dropdown lists the date options of a date poll, once, so that the
  one a participant votes from (`Bot.Discord.Domain.DatesTab`) and the one
  an organizer picks the date from (`Bot.Discord.Domain.PickDateChoice`)
  write them the same way.
  """

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.EventTime

  @typedoc """
  One option of the dropdown: its label, the date option's start on the
  poll's wall clock, its description, the zone and the tally, and its
  value, the date option's ID.
  """
  @type option :: %{label: String.t(), description: String.t(), value: String.t()}

  # Discord's select menu: at most 25 options, which a poll never passes,
  # a label and a description of at most 100 characters each, which a
  # start and a tally never reach.
  @doc """
  The dropdown's options for `options`, date options of `poll`, in the
  order given, the tally of each written by `tally`.
  """
  @spec options(DatePoll.t(), [DatePoll.option()], (DatePoll.option() -> String.t())) ::
          [option()]
  def options(%DatePoll{time_zone: time_zone}, options, tally) do
    {zone_label, starts} = EventTime.local_moments(Enum.map(options, & &1.starts_at), time_zone)

    for {start, option} <- Enum.zip(starts, options) do
      %{
        label: start,
        description: zone_label <> " · " <> tally.(option),
        value: option.option_id
      }
    end
  end
end

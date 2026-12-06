defmodule Bot.Discord.Domain.EventCard do
  @moduledoc """
  What the setup card and the status card both write of an event, written
  once so the two cannot drift: its description, or a line saying it has
  none, and when it takes place, in its own time zone and in each
  viewer's (Discord timestamp markup), and how long it lasts.
  """

  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.EventTime

  @typedoc "A field of a card: its name and its value, which may hold markup."
  @type field :: %{name: String.t(), value: String.t()}

  # Discord's limit on an embed's description.
  @max_description 4096

  @doc """
  The card's description: the event's, or a line saying it has none,
  since Discord refuses an embed whose description is empty and trims one
  that is only whitespace to nothing. The server caps a description at
  4000 graphemes, which can be more than the 4096 characters Discord
  takes, so it is cut to that (`Bot.Discord.Domain.DiscordText.cut/2`).
  """
  @spec description(String.t()) :: String.t()
  def description(description) do
    if String.trim(description) == "",
      do: "No description yet.",
      else: DiscordText.cut(description, @max_description)
  end

  @doc """
  The `When` and `Duration` fields of an event with a start: the start and
  end in the event's zone, the start in each viewer's, and the duration.
  An event with no start has neither, and each card says so its own way.
  """
  @spec schedule_fields(EventSchedule.t()) :: [field()]
  def schedule_fields(%EventSchedule{} = schedule) do
    [
      %{
        name: "When",
        value:
          EventTime.local_span(schedule) <>
            "\nIn your time zone: " <> EventTime.start_for_viewer(schedule)
      },
      %{name: "Duration", value: EventTime.duration(schedule.duration_minutes)}
    ]
  end
end

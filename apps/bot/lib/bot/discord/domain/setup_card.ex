defmodule Bot.Discord.Domain.SetupCard do
  @moduledoc """
  The private setup card an organizer sees once they drafted an event, and
  each time they refresh it: the event as it is, and the controls to set
  it up. Only the organizer sees it, so it is a snapshot that Discord lets
  the bot edit for about 15 minutes.
  """

  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventTime

  @typedoc "A field of the card: its name and its value, which may hold timestamp markup."
  @type field :: %{name: String.t(), value: String.t()}

  @typedoc "The card as an embed's parts: title, description, fields and footer."
  @type t :: %{
          title: String.t(),
          description: String.t(),
          fields: [field()],
          footer: String.t()
        }

  @doc "The card of `event`, as the server lets its organizer see it."
  @spec card(Event.t()) :: t()
  def card(%Event{status: "draft"} = event) do
    %{
      title: event.title,
      description: description(event.description),
      fields: [
        %{
          name: "When",
          value:
            EventTime.local_span(event.schedule) <>
              "\nIn your time zone: " <> EventTime.start_for_viewer(event.schedule)
        },
        %{name: "Duration", value: EventTime.duration(event.schedule.duration_minutes)}
      ],
      footer: "Draft: only its organizers see it until it is published."
    }
  end

  # Discord refuses an embed whose description is empty, and trims one
  # that is only whitespace to nothing.
  defp description(description) do
    if String.trim(description) == "", do: "No description yet.", else: description
  end
end

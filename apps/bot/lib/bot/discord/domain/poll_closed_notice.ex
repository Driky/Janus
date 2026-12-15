defmodule Bot.Discord.Domain.PollClosedNotice do
  @moduledoc """
  The poll-closed notice: the direct message the bot sends each organizer
  of an event whose date poll its deadline closed with no date chosen, so
  they know the date is theirs to pick. It is never posted in the event
  post: the organizers' call to pick must not be a public message.

  Its text says which event's poll closed, all a notification shows, and
  its embed what the vote came to: the clear leader, or that it is a tie
  between the date options it names, or that nobody is available; then
  where to pick the date, the event's setup card, which Details opens on
  the event post it links to, or `/event view` should a moderator have
  deleted that post; and the date options with their tally, as the status
  card shows them. The embed's footer is the notice's marker,
  which names the domain event the notice is for: a direct message channel
  holds the notices of every event its organizer runs, and a run that
  resumes a stopped one finds there the one already sent.
  """

  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventTime
  alias Bot.Discord.Domain.PostMessage
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Domain.TallyText

  # The most characters the event's title takes in the text, whose limit
  # is 2000.
  @max_title 1000

  @typedoc "A notice: its text, and its embed."
  @type t :: %{
          content: String.t(),
          embed: %{
            title: String.t(),
            description: String.t(),
            fields: [EventCard.field()],
            footer: String.t()
          }
        }

  @doc """
  The notice that the date poll of `event`, its current one, closed, for
  the `DatePollClosed` of envelope ID `envelope_id`.
  """
  @spec notice(Event.t(), String.t()) :: t()
  def notice(%Event{date_poll: %DatePoll{} = poll} = event, envelope_id) do
    title = DiscordText.escape_markdown_within(event.title, @max_title)

    %{
      content: "The date poll of **#{title}** closed at its deadline. The date is yours to pick.",
      embed: %{
        title: EventCard.title(event.title),
        description: outcome(poll) <> "\n\n" <> where_to_pick(event),
        fields:
          EventCard.poll_fields(
            poll,
            &TallyText.after_start(&1, poll.leader),
            "Closed at its deadline: the date is yours to pick."
          ),
        footer: marker(envelope_id)
      }
    }
  end

  defp outcome(%DatePoll{leader: {:clear_leader, option_id}} = poll) do
    {zone_label, [start]} = starts(poll, [option_id])
    "#{start} (#{zone_label}) leads."
  end

  defp outcome(%DatePoll{leader: {:tie, option_ids}} = poll) do
    {zone_label, starts} = starts(poll, option_ids)
    {others, [last]} = Enum.split(starts, -1)
    "It is a tie between #{Enum.join(others, ", ")} and #{last} (#{zone_label})."
  end

  defp outcome(%DatePoll{leader: :none}), do: "Nobody is available on any of the date options."

  # The starts of the date options `option_ids` on the poll's wall clock.
  defp starts(poll, option_ids) do
    poll.options
    |> Enum.filter(&(&1.option_id in option_ids))
    |> Enum.map(& &1.starts_at)
    |> EventTime.local_moments(poll.time_zone)
  end

  defp where_to_pick(%Event{
         discord_server_id: discord_server_id,
         forum_post: %EventForumPost{post_id: post_id}
       }) do
    post_link = "https://discord.com/channels/#{discord_server_id}/#{post_id}"

    # The bot's commands are not offered in a direct message.
    ways =
      SetupCard.ways_to_open(
        "[the event's post](#{post_link})",
        "/event view in its Discord server"
      )

    "Pick the date from the event's setup card: #{ways}."
  end

  @doc """
  Whether `messages`, of an organizer's direct message channel, hold the
  notice of the `DatePollClosed` of envelope ID `envelope_id`: a message
  the bot sent itself, carrying its marker.
  """
  @spec sent?([PostMessage.t()], String.t()) :: boolean()
  def sent?(messages, envelope_id) do
    marker = marker(envelope_id)
    Enum.any?(messages, &match?(%PostMessage{own?: true, footer: ^marker}, &1))
  end

  defp marker(envelope_id), do: "Poll-closed notice #{envelope_id}"
end

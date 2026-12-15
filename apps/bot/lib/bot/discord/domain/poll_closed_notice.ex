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
  card shows them.

  The server refuses a date option whose start has passed, which happens
  when the server, or the bot, was down past it. The server does not
  auto-accept such a leader either. So the notice says of a clear leader,
  or of those of the options of a tie, whose start has passed that they can
  no longer be picked, and what can be done instead; and once the start of
  every date option has passed, that none can, with no call to pick one.

  The embed's footer is the notice's marker, which names the domain event
  the notice is for: a direct message channel holds the notices of every event its organizer runs, and a run that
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
  the `DatePollClosed` of envelope ID `envelope_id`, as it is at `now`, the
  current instant.
  """
  @spec notice(Event.t(), String.t(), DateTime.t()) :: t()
  def notice(%Event{date_poll: %DatePoll{} = poll} = event, envelope_id, %DateTime{} = now) do
    title = DiscordText.escape_markdown_within(event.title, @max_title)
    left = what_is_left(poll, now)

    %{
      content: "The date poll of **#{title}** closed at its deadline" <> call(left),
      embed: %{
        title: EventCard.title(event.title),
        description: outcome(poll, left) <> "\n\n" <> what_to_do(left) <> where(event),
        fields:
          EventCard.poll_fields(
            poll,
            &TallyText.after_start(&1, poll.leader),
            closed(left)
          ),
        footer: marker(envelope_id)
      }
    }
  end

  # What the organizers may still pick: what the vote came to (`:outcome`);
  # what is still ahead, the clear leader or some of the options of a tie
  # having passed, which it names (`{:still_ahead, passed}`); or none, the
  # start of every one having passed (`:none`). The server's rule: a start
  # before the current instant has passed, one at it has not.
  defp what_is_left(%DatePoll{options: options, leader: leader}, now) do
    passed = for option <- options, DateTime.before?(option.starts_at, now), do: option.option_id
    leading_passed = Enum.filter(leading(leader), &(&1 in passed))

    cond do
      length(passed) == length(options) -> :none
      leading_passed == [] -> :outcome
      true -> {:still_ahead, leading_passed}
    end
  end

  defp leading({:clear_leader, option_id}), do: [option_id]
  defp leading({:tie, option_ids}), do: option_ids
  defp leading(:none), do: []

  defp call(:none),
    do: ", and the start of every date option has passed. Its date is yours to set."

  defp call(_some_left), do: ". The date is yours to pick."

  defp closed(:none),
    do: "Closed at its deadline: none of its date options can be picked any more."

  defp closed(_some_left), do: "Closed at its deadline: the date is yours to pick."

  defp outcome(%DatePoll{leader: {:clear_leader, option_id}} = poll, left) do
    {zone_label, [start]} = starts(poll, [option_id])

    passed =
      if left == :outcome,
        do: "",
        else: ", but its start has passed, so it can no longer be picked"

    "#{start} (#{zone_label}) leads#{passed}."
  end

  defp outcome(%DatePoll{leader: {:tie, option_ids}} = poll, left) do
    {zone_label, starts} = starts(poll, option_ids)
    "It is a tie between #{listed(starts)} (#{zone_label})." <> tied_passed(poll, left)
  end

  defp outcome(%DatePoll{leader: :none}, _left),
    do: "Nobody is available on any of the date options."

  defp tied_passed(poll, {:still_ahead, passed}) do
    {_zone_label, starts} = starts(poll, passed)
    they = if length(starts) == 1, do: "it", else: "they"

    " The start of #{listed(starts)} has passed, so #{they} can no longer be picked. " <>
      "Any date option still ahead can be."
  end

  defp tied_passed(_poll, _left), do: ""

  defp listed([start]), do: start

  defp listed(starts) do
    {others, [last]} = Enum.split(starts, -1)
    Enum.join(others, ", ") <> " and " <> last
  end

  # The starts of the date options `option_ids` on the poll's wall clock.
  defp starts(poll, option_ids) do
    poll.options
    |> Enum.filter(&(&1.option_id in option_ids))
    |> Enum.map(& &1.starts_at)
    |> EventTime.local_moments(poll.time_zone)
  end

  defp what_to_do(:outcome), do: "Pick the date"

  defp what_to_do({:still_ahead, _passed}),
    do: "Pick another date option, open another date poll or set the date"

  defp what_to_do(:none), do: "Open another date poll or set the date"

  defp where(%Event{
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

    " from the event's setup card: #{ways}."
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

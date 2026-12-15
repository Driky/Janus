defmodule Bot.Discord.Domain.PickDateChoice do
  @moduledoc """
  The private message a click on Pick date on the setup card (see
  `Bot.Discord.Domain.SetupCard`) is answered with: what picking the date
  does, and a dropdown (`pick_date_option:<event_id>`) of the date options
  of the event's current date poll, open or closed, earliest first, each
  with its start on the wall clock of the poll's zone and its tally. Every
  option is offered, whatever the tally: the organizers decide. One whose
  start has passed is left out, since the server refuses it.

  The dropdown carries no date poll's ID: its options are those of one
  poll, so a pick from a poll replaced since is refused for its option.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventTime
  alias Bot.Discord.Domain.TallyText

  # Never renamed: the dropdowns already shown carry it (see the README's
  # "Buttons").
  @pick "pick_date_option"

  @typedoc """
  One option of the dropdown: its label, the date option's start on the
  poll's wall clock, its description, the zone and the tally, and its
  value, the date option's ID.
  """
  @type picker_option :: %{label: String.t(), description: String.t(), value: String.t()}

  @typedoc "The dropdown the organizer picks one date option from: its ID, placeholder and options."
  @type picker :: %{
          button_id: ButtonId.t(),
          placeholder: String.t(),
          options: [picker_option(), ...]
        }

  @typedoc "The message: its text, and the dropdown under it."
  @type t :: %{content: String.t(), picker: picker()}

  @typedoc """
  Why there is nothing to pick from: the event is a draft
  (`:not_published`), has no date poll (`:no_poll`), has its date already
  (`:already_scheduled`), took place, is settling up or done
  (`:already_took_place`) or is cancelled (`:already_cancelled`), the
  reasons the server refuses a pick with; or the start of every date option
  has passed (`:every_option_passed`).
  """
  @type nothing_to_pick ::
          :not_published
          | :no_poll
          | :already_scheduled
          | :already_took_place
          | :already_cancelled
          | :every_option_passed

  @doc """
  The action of the dropdown, tied to the event, whose submission picks
  the date. Never renamed.
  """
  @spec pick_action() :: String.t()
  def pick_action, do: @pick

  @doc """
  The message for `event`, as the server lets its organizer see it, drawn
  at `now`, the current instant, or why there is nothing to pick from. The
  text is message content, which Discord reads as markdown, so it names
  the event by its title escaped
  (`Bot.Discord.Domain.DiscordText.escape_markdown/1`), to show as typed.
  """
  @spec message(Event.t(), DateTime.t()) :: {:ok, t()} | {:error, nothing_to_pick()}
  def message(
        %Event{status: "picking_a_date", date_poll: %DatePoll{} = poll} = event,
        %DateTime{} = now
      ) do
    # The server's rule: a start before the current instant has passed,
    # one at it has not.
    case Enum.reject(poll.options, &DateTime.before?(&1.starts_at, now)) do
      # Discord refuses a dropdown with no option.
      [] ->
        {:error, :every_option_passed}

      options ->
        {:ok,
         %{
           content: content(event.title, poll, length(options) < length(poll.options)),
           picker: picker(event.event_id, poll, options)
         }}
    end
  end

  def message(%Event{status: "draft"}, _now), do: {:error, :not_published}

  def message(%Event{status: status}, _now) when status in ["gauging_interest", "picking_a_date"],
    do: {:error, :no_poll}

  def message(%Event{status: "scheduled"}, _now), do: {:error, :already_scheduled}
  def message(%Event{status: "cancelled"}, _now), do: {:error, :already_cancelled}
  def message(%Event{}, _now), do: {:error, :already_took_place}

  defp content(title, poll, some_left_out?) do
    closes = if DatePoll.open?(poll), do: ", the date poll closes", else: ""

    left_out =
      if some_left_out?, do: " The date options whose start has passed are left out.", else: ""

    "Pick the date of #{DiscordText.escape_markdown(title)}. It is set for good#{closes}, and " <>
      "everyone Interested is asked to confirm they come." <> left_out
  end

  # Discord's select menu: at most 25 options, which a poll never passes,
  # a label and a description of at most 100 characters each, which a
  # start and a tally never reach.
  defp picker(event_id, poll, options) do
    {zone_label, starts} =
      EventTime.local_moments(Enum.map(options, & &1.starts_at), poll.time_zone)

    {:ok, button_id} = ButtonId.new(@pick, event_id)

    %{
      button_id: button_id,
      placeholder: "Pick the date",
      options:
        for {start, option} <- Enum.zip(starts, options) do
          %{
            label: start,
            description:
              zone_label <>
                " · " <>
                TallyText.counts(option) <> TallyText.mark(poll.leader, option.option_id),
            value: option.option_id
          }
        end
    }
  end
end

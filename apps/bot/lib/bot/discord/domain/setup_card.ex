defmodule Bot.Discord.Domain.SetupCard do
  @moduledoc """
  The private setup card an organizer sees once they drafted an event,
  each time they refresh or publish it or set its place, and whenever one
  of its organizers opens it again, from Setup card on the Overview tab
  (`Bot.Discord.Domain.OverviewTab`): the event as it
  is, where it takes place (or that no place is set yet), where its forum post is once it is published, and the
  controls to set it up, Publish while it is a draft (Draft again in its
  place once its start has passed, a call for interest's tentative one
  included, which a call for interest with no date never has), then
  Refresh, then Set date while the event gauges interest or picks a date,
  which opens the Set date form (`Bot.Discord.Domain.DateForm`), then
  Open date poll while it gauges interest, which opens the Open date poll
  form (`Bot.Discord.Domain.DatePollForm`), or Pick date while the event
  picks a date, its date poll open or closed, which answers privately
  with the date options to pick one from
  (`Bot.Discord.Domain.PickDateChoice`), then Close poll while that poll
  is open, which closes the poll for good before its deadline, choosing
  no date, or Open date poll again once it is closed, whose new poll
  replaces it, or Reschedule in Set date's place while the event is
  scheduled, which opens the Reschedule form, the Set date form's fields
  prefilled with its current date, then Set place, which opens the Set place form
  (`Bot.Discord.Domain.PlaceForm`), then Cancel event, a danger button,
  both while the event is a draft, gauging interest, picking a date or
  scheduled; Cancel event asks the
  organizer to confirm privately (Yes, cancel it, or Keep it) before the
  event is cancelled. Once the event is cancelled, or took place, the
  card offers Refresh alone and shows the status. While the event is
  frozen (the bot holds back its domain events behind a failed critical
  handler), its description is led by the line saying its updates are
  paused while a problem is fixed and nothing anyone does is lost. A call for
  interest with no date shows that it has no date yet in place of its
  start, end and duration, and an event picking a date its date poll: its
  date options, its deadline, with whether the leading date is chosen
  automatically at it (or, once it is closed, that the organizers pick the
  date, or what they can do instead once the start of every date option has
  passed), and its duration. Only the organizer sees it, so it is a
  snapshot. Discord lets the bot edit it for 15 minutes after the
  interaction that drew it, and each Refresh click is a new one, so it
  stays refreshable for as long as the organizer still sees it. It is an
  ephemeral message, gone once dismissed or once Discord reloads: Setup
  card opens a new one.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePoll
  alias Bot.Discord.Domain.DiscordText
  alias Bot.Discord.Domain.Event
  alias Bot.Discord.Domain.EventCard
  alias Bot.Discord.Domain.EventForumPost
  alias Bot.Discord.Domain.EventSchedule
  alias Bot.Discord.Domain.ForumLock

  @typedoc """
  A button under the card: its label and the ID it carries, and, for one
  whose effect is public and cannot be undone, the `:danger` style.
  """
  @type control :: %{
          required(:label) => String.t(),
          required(:button_id) => ButtonId.t(),
          optional(:style) => :danger
        }

  @typedoc """
  The card as an embed's parts (title, description, fields and footer) and
  the buttons under it, in order.
  """
  @type t :: %{
          title: String.t(),
          description: String.t(),
          fields: [EventCard.field()],
          footer: String.t(),
          controls: [control(), ...]
        }

  @typedoc "Why a click on Publish did not publish (see `publish_failure/1`)."
  @type publish_failure ::
          :start_passed
          | :no_forum_channel
          | :already_published
          | :unavailable
          | :rejected
          | :crashed

  # Never renamed: the cards already posted carry it (see the README's
  # "Buttons").
  @refresh "refresh_setup_card"
  @publish "publish_event"
  @draft_again "draft_again"
  @cancel "cancel_event"
  @set_place "set_place"
  @set_date "set_date"
  @reschedule "reschedule"
  @open_date_poll "open_date_poll"
  @pick_date "pick_date"
  @close_date_poll "close_date_poll"
  @confirm_cancel "confirm_cancel_event"
  @confirm_cancel_draft "confirm_cancel_draft"
  @keep "keep_event"

  @published_since "Nothing was cancelled: this event was published since you were asked."

  # The statuses an event can be cancelled from: every one before Took
  # place, as the server's rule has it.
  @cancellable ["draft", "gauging_interest", "picking_a_date", "scheduled"]

  @doc "The action of the Refresh button, tied to the event. Never renamed."
  @spec refresh_action() :: String.t()
  def refresh_action, do: @refresh

  @doc "The action of the Publish button, tied to the event. Never renamed."
  @spec publish_action() :: String.t()
  def publish_action, do: @publish

  @doc """
  The action of the Set place button, tied to the event, which opens the
  form that sets its place. Never renamed.
  """
  @spec set_place_action() :: String.t()
  def set_place_action, do: @set_place

  @doc """
  The action of the Set date button, tied to the event, which opens the
  form that sets its date. Never renamed.
  """
  @spec set_date_action() :: String.t()
  def set_date_action, do: @set_date

  @doc """
  The action of the Open date poll button, tied to the event, which opens
  the form that opens a date poll on it; also the Try again of a refused
  submission of that form. Never renamed.
  """
  @spec open_date_poll_action() :: String.t()
  def open_date_poll_action, do: @open_date_poll

  @doc """
  The action of the Pick date button, tied to the event, which answers
  with the date options of its date poll to pick one from. Never renamed.
  """
  @spec pick_date_action() :: String.t()
  def pick_date_action, do: @pick_date

  @doc """
  The action of the Close poll button, tied to the event and the date poll
  it was drawn for, which closes that poll early. Never renamed.
  """
  @spec close_date_poll_action() :: String.t()
  def close_date_poll_action, do: @close_date_poll

  @doc """
  The action of the Reschedule button, tied to the event, which opens the
  form that moves the date of a scheduled event. Never renamed.
  """
  @spec reschedule_action() :: String.t()
  def reschedule_action, do: @reschedule

  @doc """
  The action of the Cancel event button, tied to the event, which asks
  the organizer to confirm. Never renamed.
  """
  @spec cancel_action() :: String.t()
  def cancel_action, do: @cancel

  @doc """
  The action of the Yes, cancel it button, tied to the event, which
  cancels it. Never renamed.
  """
  @spec confirm_cancel_action() :: String.t()
  def confirm_cancel_action, do: @confirm_cancel

  @doc """
  The action of the Yes, cancel it button on the confirmation drawn for a
  draft, tied to the event, which cancels it only while it is still a
  draft: once published since, cancelling it would be public, which the
  organizer never agreed to. Never renamed.
  """
  @spec confirm_cancel_draft_action() :: String.t()
  def confirm_cancel_draft_action, do: @confirm_cancel_draft

  @doc """
  The action of the Keep it button, tied to the event, which answers that
  nothing changed. Never renamed.
  """
  @spec keep_action() :: String.t()
  def keep_action, do: @keep

  @doc """
  The action of the Draft again button, tied to the event, which is also
  the Try again of a refused submission of the form it opens. Never
  renamed.
  """
  @spec draft_again_action() :: String.t()
  def draft_again_action, do: @draft_again

  @doc """
  The card of `event`, as the server lets its organizer see it, drawn at
  `now`, the current instant. A draft's footer says only its organizers
  see it; a card still on screen once its event moved on in its lifecycle
  says the event's status instead. A draft whose start has passed at
  `now` offers Draft again in place of Publish. Discord refuses an embed
  whose texts add up to more than 6000 characters, which a date poll's
  options can pass with a long description: the description gives way to
  the other parts, as the status card's does.
  """
  @spec card(Event.t(), DateTime.t()) :: t()
  def card(%Event{} = event, %DateTime{} = now) do
    title = EventCard.title(event.title)
    footer = footer(event.status)

    fields =
      date_fields(event, now) ++
        [EventCard.field("Where", EventCard.place(event.place))] ++
        forum_post_fields(event.forum_post, event.status)

    room =
      EventCard.description_room([title, footer | Enum.flat_map(fields, &[&1.name, &1.value])])

    %{
      title: title,
      description: event |> description() |> DiscordText.cut(room),
      fields: fields,
      footer: footer,
      controls: controls(event, now)
    }
  end

  @typedoc "A private message beside the card: its text and the buttons under it."
  @type message :: %{content: String.t(), controls: [control()]}

  @doc """
  What a click on Cancel event is answered with, privately, before
  anything is cancelled: cancelling `event` cannot be undone, and is
  public once it is published (a draft becomes cancelled, and nobody but
  its organizers ever sees it), so the organizer confirms it with Yes,
  cancel it, a danger button, or answers Keep it. The confirmation is
  message content, which Discord reads as markdown, so it names the event
  by its title escaped (`Bot.Discord.Domain.DiscordText.escape_markdown/1`),
  to show as typed.
  """
  @spec cancel_confirmation(Event.t()) :: message()
  def cancel_confirmation(%Event{event_id: event_id, title: title} = event) do
    escaped_title = DiscordText.escape_markdown(title)
    consequence = cancel_consequence(event)

    %{
      content: "Cancel #{escaped_title}? #{consequence}",
      controls: [
        Map.put(control("Yes, cancel it", confirm_action(event), event_id), :style, :danger),
        control("Keep it", @keep, event_id)
      ]
    }
  end

  # A draft's organizer consents to a private cancel only: its Yes cancels
  # it only while it is still a draft.
  defp confirm_action(%Event{status: "draft"}), do: @confirm_cancel_draft
  defp confirm_action(%Event{}), do: @confirm_cancel

  @doc """
  What Yes on a draft's confirmation is answered with, privately, in its
  place, when the event was published and cancelled since the organizer
  was asked, by another click or organizer: this click cancelled nothing,
  as Keep it says of an event cancelled already.
  """
  @spec cancelled_already() :: String.t()
  def cancelled_already,
    do: "Nothing was cancelled by this click: the event was cancelled already."

  @doc """
  What Yes on a draft's confirmation is answered with, privately, in its
  place, when `event` was published since the organizer was asked: nothing
  was cancelled, since they consented to cancel a private draft only, and
  the confirmation for the event as it is now asks again, with its Yes,
  cancel it, which cancels it publicly, and Keep it; or, once the event
  was cancelled or took place since, why nothing can be confirmed, with
  no button.
  """
  @spec published_since_confirmation(Event.t()) :: message()
  def published_since_confirmation(%Event{} = event) do
    case cancellable(event) do
      :ok ->
        confirmation = cancel_confirmation(event)
        %{confirmation | content: @published_since <> " " <> confirmation.content}

      # Cancelled or took place since it was published: nothing is left to
      # confirm.
      {:error, reason} ->
        %{content: @published_since <> " " <> cancel_failure(reason), controls: []}
    end
  end

  @doc """
  What Yes on a draft's confirmation is answered with, privately, in its
  place, when the event was published since the organizer was asked and
  could not be read again to ask them anew: nothing was cancelled, and
  Cancel event on the setup card asks again.
  """
  @spec published_since() :: String.t()
  def published_since,
    do: @published_since <> " Cancel event on the setup card asks again. " <> open_again()

  defp cancel_consequence(%Event{status: "draft"}),
    do:
      "It is a draft: it becomes cancelled, nobody but its organizers ever sees it, " <>
        "and this cannot be undone."

  defp cancel_consequence(%Event{}), do: "Everyone will see it is off, and this cannot be undone."

  @doc """
  What the organizer is told, privately, once `event` is cancelled: it is
  off, which everyone will see once it was published, while a draft
  cancelled before it was published, which keeps no forum post
  reference, is kept, cancelled, and nobody but its organizers ever sees
  it; and the setup card, another message, shows it once refreshed, or
  opened again (`open_again/0`). It names the event by its title escaped, as the confirmation does.
  """
  @spec cancelled(Event.t()) :: String.t()
  def cancelled(%Event{title: title} = event) do
    escaped_title = DiscordText.escape_markdown(title)
    seen_by = seen_by(event)

    "#{escaped_title} is cancelled: #{seen_by} Refresh the setup card to see it. " <>
      open_again()
  end

  defp seen_by(%Event{forum_post: nil}),
    do: "it was a draft, and nobody but its organizers ever sees it."

  defp seen_by(%Event{}), do: "everyone will see it is off."

  @doc """
  Whether `event` can still be cancelled, as a setup card drawn earlier
  may offer Cancel event after it moved on: every status before Took
  place can, the ones the card offers Cancel event on; one cancelled
  already cannot (`:already_cancelled`), nor one that took place, is
  settling up or done (`:already_took_place`).
  """
  @spec cancellable(Event.t()) :: :ok | {:error, :already_cancelled | :already_took_place}
  def cancellable(%Event{status: status}) when status in @cancellable, do: :ok
  def cancellable(%Event{status: "cancelled"}), do: {:error, :already_cancelled}
  def cancellable(%Event{}), do: {:error, :already_took_place}

  @doc """
  What the organizer is told, privately, in place of the confirmation,
  when they keep `event` after all: nothing changed, and what the event is
  as read when they clicked, since the confirmation may be stale: not
  cancelled, cancelled already by another click or organizer, or past
  Took place.
  """
  @spec kept(Event.t()) :: String.t()
  def kept(%Event{} = event) do
    case cancellable(event) do
      :ok ->
        "Nothing changed: the event is not cancelled."

      {:error, :already_cancelled} ->
        "Nothing changed by this click: the event was cancelled already."

      {:error, :already_took_place} ->
        "Nothing changed: the event already took place."
    end
  end

  @doc """
  What the organizer is told, privately, in place of the confirmation,
  when they keep the event after all but it could not be read to say what
  it is now: nothing changed, which stays true, and why it could not be
  checked, in the words the other cards use for that cause: the server
  could not be reached or failed, or could not say who acts
  (`:unavailable`), refused (`:rejected`), or the bot failed (`:crashed`).
  """
  @spec kept_unchecked(:unavailable | :rejected | :crashed) :: String.t()
  def kept_unchecked(:unavailable),
    do:
      "Nothing changed. Could not check the event's status just now: the server could not " <>
        "be reached or failed. Try again in a moment."

  def kept_unchecked(:rejected),
    do:
      "Nothing changed. Could not check the event's status just now: the server refused. " <>
        "Ask whoever runs the bot, whose log says why."

  def kept_unchecked(:crashed),
    do:
      "Nothing changed. Could not check the event's status just now: something went wrong " <>
        "in the bot. Try again, and if it happens again, ask whoever runs the bot."

  @doc """
  What the member is told, privately, when a confirmed cancel did not
  cancel the event, or a click on Cancel event found nothing to confirm:
  only its organizers cancel it (`:not_an_organizer`); it already took
  place (`:already_took_place`); it is cancelled already
  (`:already_cancelled`); or as for a refresh.
  """
  @spec cancel_failure(
          :not_an_organizer
          | :already_took_place
          | :already_cancelled
          | :unavailable
          | :rejected
          | :crashed
        ) :: String.t()
  def cancel_failure(:not_an_organizer),
    do: "Could not cancel this event: only its organizers can cancel it."

  def cancel_failure(:already_took_place),
    do:
      "Could not cancel this event: it already took place, and only an event that has " <>
        "not can be cancelled."

  def cancel_failure(:already_cancelled),
    do: "Could not cancel this event: it is cancelled already."

  def cancel_failure(:unavailable),
    do:
      "Could not cancel this event: the server could not be reached or failed. " <>
        "Try again in a moment."

  def cancel_failure(:rejected),
    do:
      "Could not cancel this event: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def cancel_failure(:crashed),
    do:
      "Could not cancel this event: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  @doc """
  What the card shows once its event is no longer available to the Person:
  deleted, or a draft they no longer organize, which the server does not
  tell apart.
  """
  @spec no_longer_available() :: String.t()
  def no_longer_available, do: "This event is no longer available to you."

  @doc """
  The way back to a setup card, for the end of an answer that sends its
  organizer to the card from another private message: the card is an
  ephemeral message, gone once dismissed or once Discord reloads. Setup
  card is on the event's Overview tab, which Details on the event's post
  opens, or `/event view`, for a draft, or an event whose post is not
  recorded yet, which have no Details.
  """
  @spec open_again() :: String.t()
  def open_again,
    do:
      "If the card is gone, #{ways_to_open("the event's post", "/event view")}, to open it again."

  @doc """
  The ways to a setup card, for a message that sends its organizer there:
  Details on the event's post, named as `post`, or `/event view`, named as
  `event_view`, when there is no post to click on.
  """
  @spec ways_to_open(String.t(), String.t()) :: String.t()
  def ways_to_open(post, event_view),
    do: "click Details on #{post}, or use #{event_view}, then Setup card"

  @doc """
  What the member is told, privately, when a refresh failed and the card
  was left as it was: the server could not be reached, failed, or could
  not say who acts (`:unavailable`), refused (`:rejected`), or the bot
  crashed (`:crashed`).
  """
  @spec refresh_failure(:unavailable | :rejected | :crashed) :: String.t()
  def refresh_failure(:unavailable),
    do:
      "Could not refresh this card: the server could not be reached or failed. " <>
        "Try again in a moment."

  def refresh_failure(:rejected),
    do:
      "Could not refresh this card: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def refresh_failure(:crashed),
    do:
      "Could not refresh this card: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  @doc """
  What the member is told, privately, in place of the card, when the
  Overview tab's Setup card could not open it: there is no event they may
  see (`:not_found`), they do not organize it, or no more since the button
  was drawn (`:not_an_organizer`), or the server could not be reached or
  failed, or could not say who acts (`:unavailable`), refused
  (`:rejected`), or the bot failed (`:crashed`). Clicking again is safe,
  since it only reads.
  """
  @spec open_failure(:not_found | :not_an_organizer | :unavailable | :rejected | :crashed) ::
          String.t()
  def open_failure(:not_found), do: no_longer_available()

  def open_failure(:not_an_organizer),
    do: "Could not open the setup card: only the event's organizers can open it."

  def open_failure(:unavailable),
    do:
      "Could not open the setup card: the server could not be reached or failed. " <>
        "Try again in a moment."

  def open_failure(:rejected),
    do:
      "Could not open the setup card: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def open_failure(:crashed),
    do:
      "Could not open the setup card: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  @doc """
  What the member is told, privately, when a click on Publish did not
  publish and the card was left as it was: the draft's start has passed
  (`:start_passed`), and since a draft's start cannot be changed yet, the
  way on is to draft it again, from the Draft again button the message
  carries (`publish_failure_controls/2`), with a later start or, if it
  is a call for interest, with no date, which the message says in words
  true of either mode since it is written without the draft's mode; the
  Discord server has no forum channel yet, which a Discord server admin
  sets with `/setup` (`:no_forum_channel`); the event was published
  already but reading it again to redraw the card failed
  (`:already_published`); or as for a refresh.
  """
  @spec publish_failure(publish_failure()) :: String.t()
  def publish_failure(:start_passed),
    do:
      "Could not publish this event: its start has passed. A draft's start cannot be " <>
        "changed yet: draft it again with a later start, from the Draft again button " <>
        "below, which opens this draft's form, a fixed date's or a call for interest's, " <>
        "filled in from it. If it is a call for interest, its form also drafts it with " <>
        "no date: leave the start and duration empty."

  def publish_failure(:no_forum_channel),
    do:
      "Could not publish this event: this Discord server has no forum for events yet. " <>
        "A Discord server admin must run /setup first, then click Publish again."

  def publish_failure(:already_published),
    do:
      "This event is already published, but the bot could not read it again just now. " <>
        "Refresh this card to see it."

  def publish_failure(:unavailable),
    do:
      "Could not publish this event: the server could not be reached or failed. " <>
        "Try again in a moment."

  def publish_failure(:rejected),
    do:
      "Could not publish this event: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def publish_failure(:crashed),
    do:
      "Could not publish this event: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  @doc """
  What the member is told, privately, when a click on Draft again opened
  no form because the draft could not be read to prefill it: the server
  could not be reached or failed (`:unavailable`), refused (`:rejected`),
  or the read crashed in the bot (`:crashed`), as for a refresh.
  """
  @spec draft_again_failure(:unavailable | :rejected | :crashed) :: String.t()
  def draft_again_failure(:unavailable),
    do:
      "Could not open the form to draft this event again: the server could not be " <>
        "reached or failed. Try again in a moment."

  def draft_again_failure(:rejected),
    do:
      "Could not open the form to draft this event again: the server refused. Ask whoever " <>
        "runs the bot, whose log says why."

  def draft_again_failure(:crashed),
    do:
      "Could not open the form to draft this event again: something went wrong in the bot. " <>
        "Try again, and if it happens again, ask whoever runs the bot."

  @doc """
  The buttons under what the member is told when a click on Publish did
  not publish the event `event_id` for `reason`: Draft again, tied to the
  event, when its start has passed (`:start_passed`), since the way on is a
  new draft prefilled from it; none otherwise.
  """
  @spec publish_failure_controls(publish_failure(), String.t()) :: [control()]
  def publish_failure_controls(:start_passed, event_id),
    do: [control("Draft again", @draft_again, event_id)]

  def publish_failure_controls(_reason, _event_id), do: []

  # A frozen event's description is led by the line saying its updates are
  # paused while a problem is fixed.
  defp description(%Event{description: description} = event) do
    case EventCard.paused_lines(event) do
      [] -> EventCard.description(description)
      lines -> EventCard.description(Enum.join(lines, "\n\n"), description)
    end
  end

  # Where a published event is posted, as a channel mention, which Discord
  # shows as the post's title and links to. A draft has no post.
  defp forum_post_fields(nil, _status), do: []

  # The bot creates the post from the stream once the event is published;
  # until the server has its ID, the card says it is coming, in the forum
  # fixed at publish. An event that took place first never gets one: a
  # locked forum requires a tag on every post, and Took place has none.
  defp forum_post_fields(
         %EventForumPost{post_id: nil, forum_channel_id: forum_channel_id},
         status
       ) do
    value =
      if ForumLock.never_tagged?(status),
        do:
          "None yet. The event took place before its post could be created: it gets one, " <>
            "closed and locked, once it is done.",
        else: "On its way to <##{forum_channel_id}>. Refresh this card to see it."

    [EventCard.field("Forum post", value)]
  end

  defp forum_post_fields(%EventForumPost{post_id: post_id}, _status),
    do: [EventCard.field("Forum post", "<##{post_id}>")]

  # An event with no start yet and no date poll, a call for interest
  # with no date, has nothing to show in either zone, nor a duration: the
  # card says what it is instead. One picking a date shows its date poll,
  # and, once it is closed and the start of every date option has passed,
  # what the organizers can do instead of picking one.
  defp date_fields(%Event{status: "picking_a_date", date_poll: %DatePoll{} = poll} = event, now) do
    if DatePoll.still_ahead(poll, now) == [],
      do:
        EventCard.poll_fields(
          poll,
          fn _option -> "" end,
          "Closed: the start of every date option has passed, so none can be picked. Open a " <>
            "new date poll, or use Set date."
        ),
      else: EventCard.date_fields(event)
  end

  defp date_fields(%Event{} = event, _now) do
    case EventCard.date_fields(event) do
      [] -> [EventCard.field("When", "No date yet: a call for interest, to see who would come.")]
      fields -> fields
    end
  end

  defp footer("draft"), do: "Draft: only its organizers see it until it is published."

  # The status as the server names it, in words: `gauging_interest` is
  # "gauging interest".
  defp footer(status), do: "Status: " <> String.replace(status, "_", " ") <> "."

  # The card's buttons, in order. Each is tied to the event, so the click
  # says which event it is about. Only a draft can be published, and not
  # once its start has passed: it can only be drafted again then.
  defp controls(%Event{status: "draft", event_id: event_id} = event, now) do
    first =
      if start_passed?(event.schedule, now),
        do: control("Draft again", @draft_again, event_id),
        else: control("Publish", @publish, event_id)

    [
      first,
      control("Refresh", @refresh, event_id),
      control("Set place", @set_place, event_id),
      cancel_control(event_id)
    ]
  end

  # A published event whose date is not fixed yet takes a date, set for
  # good: Set date comes before Set place, the bigger decision first. One
  # gauging interest can have its date voted on instead: Open date poll
  # follows Set date.
  defp controls(%Event{status: "gauging_interest", event_id: event_id}, _now),
    do: [
      control("Refresh", @refresh, event_id),
      control("Set date", @set_date, event_id),
      control("Open date poll", @open_date_poll, event_id),
      control("Set place", @set_place, event_id),
      cancel_control(event_id)
    ]

  # An event picking a date has its date poll, and still takes a date set
  # directly. Pick date follows Set date, its poll open or closed: the
  # other way to its date, for good too. Close poll comes next while the
  # poll is open: it closes once, so a closed one offers Open date poll in
  # its place, to vote again on other dates.
  defp controls(%Event{status: "picking_a_date", event_id: event_id} = event, _now) do
    [
      control("Refresh", @refresh, event_id),
      control("Set date", @set_date, event_id),
      control("Pick date", @pick_date, event_id)
    ] ++
      poll_controls(event) ++
      [control("Set place", @set_place, event_id), cancel_control(event_id)]
  end

  # A scheduled event's date moves by a reschedule: Reschedule takes Set
  # date's place, the bigger decision first.
  defp controls(%Event{status: "scheduled", event_id: event_id}, _now),
    do: [
      control("Refresh", @refresh, event_id),
      control("Reschedule", @reschedule, event_id),
      control("Set place", @set_place, event_id),
      cancel_control(event_id)
    ]

  # Cancelled is reachable from any status before Took place, and the
  # place can be set on each of them.
  defp controls(%Event{status: status, event_id: event_id}, _now)
       when status in @cancellable,
       do: [
         control("Refresh", @refresh, event_id),
         control("Set place", @set_place, event_id),
         cancel_control(event_id)
       ]

  defp controls(%Event{event_id: event_id}, _now), do: [control("Refresh", @refresh, event_id)]

  defp poll_controls(%Event{date_poll: %DatePoll{} = poll, event_id: event_id}) do
    if DatePoll.open?(poll) do
      {:ok, button_id} = ButtonId.new_for_date_poll(@close_date_poll, event_id, poll.date_poll_id)
      [%{label: "Close poll", button_id: button_id}]
    else
      [control("Open date poll", @open_date_poll, event_id)]
    end
  end

  defp poll_controls(%Event{date_poll: nil}), do: []

  # The server's rule: a start before the current instant has passed, one
  # at it has not. A draft with no start has none to pass.
  defp start_passed?(nil, _now), do: false

  defp start_passed?(%EventSchedule{starts_at: starts_at}, now),
    do: DateTime.before?(starts_at, now)

  # Cancelling is public and cannot be undone.
  defp cancel_control(event_id),
    do: Map.put(control("Cancel event", @cancel, event_id), :style, :danger)

  defp control(label, action, event_id) do
    {:ok, button_id} = ButtonId.new(action, event_id)
    %{label: label, button_id: button_id}
  end
end

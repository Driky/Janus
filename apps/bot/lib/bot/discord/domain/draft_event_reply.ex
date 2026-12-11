defmodule Bot.Discord.Domain.DraftEventReply do
  @moduledoc """
  The private reply to a member whose event was not drafted: what happened
  and what to do. Every such reply carries a Try again button, which
  clicks the button that opened the form again (`controls/1`): the button
  of the form's mode, which opens it empty but for its suggested time
  zone, or Draft again, which reads the draft again and opens the form prefilled from
  it, or, when the draft is gone or no longer a draft, or the read fails,
  answers why it could not, as its own click does. Discord cannot open a
  form in answer to a form, and a button's custom ID cannot carry what the
  member typed, so what was typed is lost either way: Try again on a Draft
  again form refills it from the draft, not from the refused attempt.

  It also holds the reply to a member whose event was drafted but whose
  setup card the bot could not draw (`card_not_shown/0`). That reply
  carries no Try again button: a new form is a new draft request, under a
  new idempotency key, so trying again would draft a second event.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Domain.ModeChoice

  @typedoc """
  Why an event was not drafted:

    * `:person_unresolved`: the server did not resolve who acts;
    * `:missing_start`: a duration was typed with no start, which a call
      for interest leaves empty too, and the bot asked the server nothing;
    * `:invalid_start`, `:invalid_duration`: the bot could not read the
      start or the duration, and asked the server nothing;
    * `:missing_duration`, `:missing_time_zone`,
      `:missing_duration_and_time_zone`: a start was typed, which makes a
      fixed date, without its duration, its time zone or both, and the bot
      asked the server nothing;
    * `:unavailable`: the server could not be reached, timed out, failed
      (5xx), gave up waiting for the request (408) or limited the bot's
      rate (429), even after one more try;
    * `:no_forum_channel`: the Discord server has no forum channel yet,
      which a Discord server admin sets with `/setup`, so the server
      drafts nothing there;
    * `:blank_title`, `:unknown_time_zone`: the server refused the title or
      the time zone;
    * `{:refused_start, why}`: the server refused the start, saying why in
      its own words (a time the zone's clocks skip, or one in the past);
    * `:rejected`: the server refused the request otherwise, or answered
      what the bot does not expect;
    * `:crashed`: something went wrong in the bot.
  """
  @type failure ::
          :person_unresolved
          | :missing_start
          | :invalid_start
          | :invalid_duration
          | :missing_duration
          | :missing_time_zone
          | :missing_duration_and_time_zone
          | :unavailable
          | :no_forum_channel
          | :blank_title
          | :unknown_time_zone
          | {:refused_start, String.t()}
          | :rejected
          | :crashed

  @prefix "Your event was not drafted: "

  # A start makes a fixed date; the member may have meant a call for
  # interest, which leaves it empty, and the duration too.
  @call_for_interest_hint "Leave both the start and the duration empty for a call for " <>
                            "interest, with no date yet. Try again."

  # The actions of the forms whose submission is drafted.
  @new_event_form DraftEventForm.action(:fixed_date)
  @call_for_interest_form DraftEventForm.action(:call_for_interest)
  @draft_again_forms [
    DraftEventForm.draft_again_action(:fixed_date),
    DraftEventForm.draft_again_action(:call_for_interest)
  ]

  @doc "The reply's text for `failure`."
  @spec failure(failure()) :: String.t()
  def failure(:person_unresolved),
    do:
      @prefix <>
        "the bot could not find out who you are, as the server did not answer. " <>
        "Try again in a moment."

  def failure(:missing_start),
    do:
      @prefix <>
        "a duration needs a start, such as 2027-03-14 19:30. " <> @call_for_interest_hint

  def failure(:invalid_start),
    do:
      @prefix <>
        "write the start as YYYY-MM-DD HH:MM on a 24-hour clock, such as 2027-03-14 19:30. " <>
        "Try again."

  def failure(:invalid_duration),
    do:
      @prefix <>
        "write the duration in days, hours and minutes, such as 2h30, 90m or 1d, " <>
        "from 1 minute to 30 days. Try again."

  def failure(:missing_duration),
    do:
      @prefix <>
        "a start needs a duration, such as 2h30, 90m or 1d. " <> @call_for_interest_hint

  def failure(:missing_time_zone),
    do:
      @prefix <>
        "a start needs a time zone, an IANA name such as Europe/Paris. " <>
        @call_for_interest_hint

  def failure(:missing_duration_and_time_zone),
    do:
      @prefix <>
        "a start needs a duration, such as 2h30, and a time zone, an IANA name such as " <>
        "Europe/Paris. " <> @call_for_interest_hint

  def failure(:unavailable),
    do: @prefix <> "the server could not be reached or failed. Try again in a moment."

  def failure(:no_forum_channel),
    do:
      @prefix <>
        "this Discord server has no forum for events yet. A Discord server admin must run " <>
        "/setup first, then you can try again."

  def failure(:blank_title),
    do: @prefix <> "its title is only spaces. Try again with a title."

  def failure(:unknown_time_zone),
    do:
      @prefix <>
        "the server does not know that time zone. Use an IANA name, such as Europe/Paris " <>
        "or America/New_York. Try again."

  def failure({:refused_start, why}), do: @prefix <> why <> ". Try again."

  def failure(:rejected),
    do: @prefix <> "the server refused it. Ask whoever runs the bot, whose log says why."

  def failure(:crashed),
    do:
      @prefix <>
        "something went wrong in the bot. Try again, and if it happens again, " <>
        "ask whoever runs the bot."

  @doc """
  The private answer, in place of the form, to a member who asks to draft
  an event in a Discord server with no forum channel yet, where the
  server drafts nothing: nothing was typed, so nothing is lost.
  """
  @spec no_forum_channel() :: String.t()
  def no_forum_channel,
    do:
      "Events cannot be drafted in this Discord server yet: it has no forum for events. " <>
        "A Discord server admin must run /setup first."

  @doc """
  The reply's text when the server drafted the event but drawing its setup
  card crashed in the bot.
  """
  @spec card_not_shown() :: String.t()
  def card_not_shown,
    do:
      "Your event was drafted, but something went wrong in the bot while showing its " <>
        "setup card. Do not draft it again: ask whoever runs the bot, whose log names the event."

  @doc """
  The buttons under a reply for a failure of the form submitted under
  `form_id`: Try again, which carries the action of the button that opens
  that form, so a click opens it again. Under the New event form's
  (`draft_event`), the Fixed date button's (`draft_event`); under the
  Call for interest form's (`draft_call_for_interest`), the Call for
  interest button's (`draft_call_for_interest`); under either Draft again
  form's (`draft_again:<event_id>` or
  `draft_again_call_for_interest:<event_id>`), the Draft again button of
  the same draft (`draft_again:<event_id>`), which reads the draft again
  to open the form of its mode, prefilled.

  Raises for any other form ID: there is a Try again only for the
  forms `Bot.Discord.Infrastructure.ModalRouter` hands to
  `Bot.Discord.Infrastructure.DraftEventSubmission`, under the tie its
  route gives each, and the router hands it no other.
  """
  @spec controls(ButtonId.t()) :: [%{label: String.t(), button_id: ButtonId.t()}, ...]
  def controls(form_id) do
    {:ok, button_id} = try_again(ButtonId.action(form_id), ButtonId.event_id(form_id))
    [%{label: "Try again", button_id: button_id}]
  end

  defp try_again(@new_event_form, nil = _event_id),
    do: ButtonId.new(ModeChoice.action(:fixed_date))

  defp try_again(@call_for_interest_form, nil = _event_id),
    do: ButtonId.new(ModeChoice.action(:call_for_interest))

  defp try_again(form_action, event_id) when form_action in @draft_again_forms,
    do: ButtonId.new(SetupCard.draft_again_action(), event_id)
end

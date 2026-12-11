defmodule Bot.Discord.Domain.PlaceForm do
  @moduledoc """
  The Set place form, which the setup card's Set place button opens under
  the custom ID `set_place:<event_id>`, tied to the event whose place it
  sets: one field, Place, since the New event forms are at Discord's
  limit of five, so the place is set from a form of its own once the
  event is drafted.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventForm

  # Never renamed: a form a member has open carries it, and Discord hands
  # it back with the submission (see the README's "Buttons"). A form's
  # actions are routed apart from a button's, so it shares the name of the
  # button that opens it.
  @action "set_place"

  # Discord's limit on an embed field's value, where the place is shown,
  # and the server's bound on a place.
  @max_length 1024

  @doc "The action of the Set place form, tied to the event. Never renamed."
  @spec action() :: String.t()
  def action, do: @action

  @doc """
  The form that sets the place of the event `event_id`. Its field is not
  prefilled: the setup card it opens from shows the place.
  """
  @spec form(String.t()) :: DraftEventForm.t()
  def form(event_id) do
    {:ok, form_id} = ButtonId.new(@action, event_id)

    %{
      form_id: form_id,
      title: "Set place",
      fields: [
        %{
          id: "place",
          label: "Place",
          style: :short,
          required?: false,
          min_length: 0,
          max_length: @max_length,
          placeholder: "Where it takes place. Leave it empty to clear the place.",
          value: nil
        }
      ]
    }
  end

  @doc """
  The place a submitted form asks for, from its fields by their IDs: as
  typed, which the server trims, a blank one clearing the place, or nil,
  no place, for a field Discord handed back empty or left out.
  """
  @spec read(%{String.t() => String.t()}) :: String.t() | nil
  def read(submitted) do
    case Map.get(submitted, "place", "") do
      "" -> nil
      place -> place
    end
  end

  @typedoc """
  Why a submitted Set place form did not set the place: as the server
  port gives it (see `t:Bot.Discord.Application.Server.set_place_failure/0`),
  or a crash in the bot (`:crashed`).
  """
  @type failure ::
          :not_found
          | :not_an_organizer
          | :already_took_place
          | :already_cancelled
          | :place_too_long
          | :unavailable
          | :rejected
          | :crashed

  @doc """
  What the member is told, privately, when the place was not set and the
  setup card left as it was: there is no event they may see
  (`:not_found`), deleted or a draft they do not organize, which the
  server does not tell apart; only its organizers set it
  (`:not_an_organizer`); the event took place (`:already_took_place`) or
  is cancelled (`:already_cancelled`); the place is longer than the
  server keeps (`:place_too_long`); the server could not be reached,
  failed, or could not say who acts (`:unavailable`), refused
  (`:rejected`), or the bot crashed (`:crashed`). It never repeats the
  place the member typed.
  """
  @spec failure(failure()) :: String.t()
  def failure(:not_found),
    do: "Could not set the place: this event is no longer available to you."

  def failure(:not_an_organizer),
    do: "Could not set the place: only the event's organizers can set it."

  def failure(:already_took_place),
    do:
      "Could not set the place: the event already took place, and only an event that has " <>
        "not can have its place set."

  def failure(:already_cancelled), do: "Could not set the place: the event is cancelled."

  def failure(:place_too_long),
    do:
      "Could not set the place: it is too long. Shorten it to at most #{@max_length} " <>
        "characters, then click Set place again."

  def failure(:unavailable),
    do:
      "Could not set the place: the server could not be reached or failed. " <>
        "Try again in a moment."

  def failure(:rejected),
    do:
      "Could not set the place: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def failure(:crashed),
    do:
      "Could not set the place: something went wrong in the bot. Try again, and if " <>
        "it happens again, ask whoever runs the bot."

  @doc """
  What the member is told, privately, when the place was set but drawing
  the setup card again failed in the bot: the place is set, and Refresh
  shows it, so they need not set it again.
  """
  @spec card_not_redrawn() :: String.t()
  def card_not_redrawn,
    do: "The place is set, but the bot could not redraw this card. Refresh it to see the place."
end

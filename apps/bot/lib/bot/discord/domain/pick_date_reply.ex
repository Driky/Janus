defmodule Bot.Discord.Domain.PickDateReply do
  @moduledoc """
  The private messages to an organizer who picks the date: in place of the
  dropdown a click on Pick date on the setup card is answered with
  (`Bot.Discord.Domain.PickDateChoice`), why there is none; beside that
  dropdown, which stays as it was drawn, why a pick did not set the date,
  or that it did and the setup card could not be drawn in its place.
  """

  alias Bot.Discord.Domain.PickDateChoice
  alias Bot.Discord.Domain.SetupCard

  @typedoc """
  Why a click on Pick date offered no date option: there is nothing to
  pick from (`t:Bot.Discord.Domain.PickDateChoice.nothing_to_pick/0`); no
  event the Person may see (`:not_found`); the server could not be reached
  or failed, or could not say who acts (`:unavailable`), refused
  (`:rejected`); or the bot crashed (`:crashed`).
  """
  @type not_offered ::
          PickDateChoice.nothing_to_pick() | :not_found | :unavailable | :rejected | :crashed

  @typedoc """
  Why a pick in the dropdown is not known to have set the date: as the
  server port gives it
  (`t:Bot.Discord.Application.Server.pick_date_failure/0`), or a crash in
  the bot (`:crashed`).
  """
  @type not_picked ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :no_poll
          | :already_scheduled
          | :already_took_place
          | :already_cancelled
          | :option_passed
          | :poll_changed
          | :unavailable
          | :rejected
          | :crashed

  @not_offered "Could not offer the date options: "
  @not_picked "Could not pick the date: "
  @not_confirmed "Could not confirm that the date was picked: "

  @doc """
  What the member is told, privately, when a click on Pick date offered
  no date option: why, and what may fix it. The click picked nothing, so
  clicking again is safe.
  """
  @spec not_offered(not_offered()) :: String.t()
  def not_offered(:every_option_passed),
    do:
      @not_offered <>
        "the start of every one of them has passed. Open a new date poll, or use Set date."

  def not_offered(:unavailable),
    do: @not_offered <> "the server could not be reached or failed. Try again in a moment."

  def not_offered(:crashed),
    do:
      @not_offered <>
        "something went wrong in the bot. Try again, and if it happens again, ask whoever " <>
        "runs the bot."

  def not_offered(reason), do: @not_offered <> why(reason)

  @doc """
  What the member is told, privately, when a pick did not set the date:
  why, and what may fix it. A date option whose start passed since the
  dropdown was drawn (`:option_passed`) leaves the others, a new poll or
  Set date; one of a poll replaced since (`:poll_changed`) sends them to
  Pick date, which offers the current one's. When the server could not be
  reached, failed, or could not say who acts (`:unavailable`), or the bot
  crashed (`:crashed`), the date may be picked all the same, its answer
  lost, so the message claims neither and sends them to the setup card,
  which shows the date once it is. Picking again is safe: a date is picked
  once.
  """
  @spec not_picked(not_picked()) :: String.t()
  def not_picked(:option_passed),
    do:
      @not_picked <>
        "the start of that date option has passed. Pick another one, open a new date poll, " <>
        "or use Set date."

  def not_picked(:poll_changed),
    do:
      @not_picked <>
        "the date poll changed since these date options were drawn. Click Pick date on the " <>
        "setup card again to pick from the new one. " <> SetupCard.open_again()

  def not_picked(:not_an_organizer),
    do: @not_picked <> "only the event's organizers can pick it."

  def not_picked(:unavailable),
    do:
      @not_confirmed <>
        "the server could not be reached or failed. Refresh the setup card in a moment, and " <>
        "if it shows no date, pick again. " <> SetupCard.open_again()

  def not_picked(:crashed),
    do:
      @not_confirmed <>
        "something went wrong in the bot. Refresh the setup card, and if it shows no date, " <>
        "pick again. If it happens again, ask whoever runs the bot. " <> SetupCard.open_again()

  def not_picked(reason), do: @not_picked <> why(reason)

  @doc """
  What the member is told, privately, when the date is picked but the
  setup card could not be drawn in place of the dropdown: Refresh on the
  one above shows it, so they need not pick again.
  """
  @spec card_not_drawn() :: String.t()
  def card_not_drawn,
    do:
      "The date is picked, but the bot could not draw the setup card here. Refresh the setup " <>
        "card to see the date. " <> SetupCard.open_again()

  # The reasons a click and a pick share, in the same words.
  defp why(:no_poll), do: "the event has no date poll. Open one, or use Set date."
  defp why(:not_published), do: "the event is a draft, which has no date poll."

  defp why(:already_scheduled),
    do:
      "the event is scheduled already, its date fixed. Refresh the setup card to see it. " <>
        SetupCard.open_again()

  defp why(:already_took_place), do: "the event already took place."
  defp why(:already_cancelled), do: "the event is cancelled."
  defp why(:not_found), do: "this event is no longer available to you."
  defp why(:rejected), do: "the server refused. Ask whoever runs the bot, whose log says why."
end

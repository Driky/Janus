defmodule Bot.Discord.Domain.PickDateReply do
  @moduledoc """
  The private messages to an organizer who clicked Pick date on the setup
  card (see `Bot.Discord.Domain.SetupCard`) when there was no dropdown to
  answer with (`Bot.Discord.Domain.PickDateChoice`): why not.
  """

  alias Bot.Discord.Domain.PickDateChoice

  @typedoc """
  Why a click on Pick date offered no date option: there is nothing to
  pick from (`t:Bot.Discord.Domain.PickDateChoice.nothing_to_pick/0`); no
  event the Person may see (`:not_found`); the server could not be reached
  or failed, or could not say who acts (`:unavailable`), refused
  (`:rejected`); or the bot crashed (`:crashed`).
  """
  @type not_offered ::
          PickDateChoice.nothing_to_pick() | :not_found | :unavailable | :rejected | :crashed

  @not_offered "Could not offer the date options: "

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

  def not_offered(:no_poll),
    do: @not_offered <> "the event has no date poll. Open one, or use Set date."

  def not_offered(:not_published),
    do: @not_offered <> "the event is a draft, which has no date poll."

  def not_offered(:already_scheduled),
    do:
      @not_offered <>
        "the event is scheduled already, its date fixed. Refresh the setup card to see it."

  def not_offered(:already_took_place), do: @not_offered <> "the event already took place."
  def not_offered(:already_cancelled), do: @not_offered <> "the event is cancelled."
  def not_offered(:not_found), do: @not_offered <> "this event is no longer available to you."

  def not_offered(:unavailable),
    do: @not_offered <> "the server could not be reached or failed. Try again in a moment."

  def not_offered(:rejected),
    do: @not_offered <> "the server refused. Ask whoever runs the bot, whose log says why."

  def not_offered(:crashed),
    do:
      @not_offered <>
        "something went wrong in the bot. Try again, and if it happens again, ask whoever " <>
        "runs the bot."
end

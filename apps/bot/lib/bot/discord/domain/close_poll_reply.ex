defmodule Bot.Discord.Domain.ClosePollReply do
  @moduledoc """
  The private messages to an organizer who clicked Close poll on the setup
  card (see `Bot.Discord.Domain.SetupCard`) when the card could not be
  redrawn with the date poll closed: why it was not closed, or that it was
  and the card could not be redrawn. Each is a message of its own beside
  the card, which stays as it was drawn.
  """

  @typedoc """
  Why a click on Close poll is not known to have closed the poll: as the
  server port gives it (see
  `t:Bot.Discord.Application.Server.close_date_poll_failure/0`), or a crash
  in the bot (`:crashed`).
  """
  @type failure ::
          :not_found
          | :not_an_organizer
          | :not_published
          | :no_poll
          | :poll_changed
          | :unavailable
          | :rejected
          | :crashed

  @doc """
  What the member is told when the click did not close the poll: there is
  no event they may see (`:not_found`), deleted or a draft they do not
  organize, which the server does not tell apart; only its organizers
  close its poll (`:not_an_organizer`); the event is a draft
  (`:not_published`), no poll was ever opened on it (`:no_poll`), or another
  poll replaced the one on the card (`:poll_changed`), which Refresh shows,
  with Close poll only if it is still open; or the server refused
  (`:rejected`). When the server could not be reached,
  failed, or could not say who acts (`:unavailable`), or the bot crashed
  (`:crashed`), the poll may have closed all the same, its answer lost, so
  the message claims neither and sends them to the card, which offers
  Close poll only while the poll is open.
  """
  @spec failure(failure()) :: String.t()
  def failure(:not_found),
    do: "Could not close the date poll: this event is no longer available to you."

  def failure(:not_an_organizer),
    do: "Could not close the date poll: only the event's organizers can close it."

  def failure(:not_published),
    do: "Could not close the date poll: the event is a draft, which has none."

  def failure(:no_poll),
    do: "Could not close the date poll: none was ever opened on this event."

  def failure(:poll_changed),
    do:
      "Could not close the date poll: another one was opened since this card was drawn. " <>
        "Refresh this card to see where it stands. If the card still offers Close poll, " <>
        "that closes the new one."

  def failure(:unavailable),
    do:
      "Could not confirm that the date poll closed: the server could not be reached or " <>
        "failed. Refresh this card in a moment, and click Close poll again if it still " <>
        "offers it."

  def failure(:rejected),
    do:
      "Could not close the date poll: the server refused. Ask whoever runs the bot, " <>
        "whose log says why."

  def failure(:crashed),
    do:
      "Could not confirm that the date poll closed: something went wrong in the bot. " <>
        "Refresh this card, and click Close poll again if it still offers it. If it " <>
        "happens again, ask whoever runs the bot."

  @doc """
  What the member is told when the poll is closed but the setup card could
  not be drawn again, the event not read again or the card not drawn:
  Refresh shows it, so they need not close it again.
  """
  @spec card_not_redrawn() :: String.t()
  def card_not_redrawn,
    do:
      "The date poll is closed, but the bot could not redraw this card. Refresh it to see " <>
        "where the event stands."
end

defmodule Bot.Discord.Infrastructure.CloseDatePollButton do
  @moduledoc """
  The handler of the Close poll button on the setup card of an event whose
  date poll is open (`close_date_poll:<event_id>:<date_poll_id>`, see
  `Bot.Discord.Domain.SetupCard`), drawn for that poll. The click is acknowledged with a
  deferred update (type 6) of the card it sits on. Once the interaction
  handling resolved the acting Person, it asks the server to close that
  poll for that Person (the port's `close_date_poll`,
  `POST /api/events/{id}/date-poll/close`, `closeDatePoll`), which answers
  the poll, then reads the event again for that Person and redraws the
  card from it (see `Bot.Discord.Infrastructure.SetupCardChange`): still
  picking a date, its poll closed, with Open date poll in Close poll's
  place. Only the event's organizers close it, whatever their role in its
  Discord server, so no Discord server context goes with it. The server
  records
  `DatePollClosed`, from which the bot draws the event's post
  (`Bot.Discord.Infrastructure.DatePollClosedHandler`).

  A poll closed already, by its deadline, another click or anything else
  since the card was drawn, is answered as it is, so the card is redrawn
  all the same, as the event is now, and clicking twice is safe. One that
  another poll replaced since is refused: a poll closes for good, so a
  card left behind never closes a poll the organizer has not seen.

  When the poll is closed but the event could not be read again or the
  card not drawn, a private message says the poll is closed and to refresh
  the card, and the interaction ends done. When it is not known to be
  closed, the card stays as it was and a private message beside it says
  why (`Bot.Discord.Domain.ClosePollReply.failure/1`), the interaction
  ending refused with the reason: no event the Person may see
  (`:not_found`), a Person who does not organize it (`:not_an_organizer`),
  a draft (`:not_published`), an event with no poll (`:no_poll`), a
  poll replaced since (`:poll_changed`), the
  server unreachable or failing, or the Person not resolved
  (`:unavailable`), the server refusing (`:rejected`), or a crash in the
  bot (`:crashed`, logged without its arguments).
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.ClosePollReply
  alias Bot.Discord.Infrastructure.SetupCardChange

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(_interaction, _button_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id, {:resolved, _member, person}) do
    event_id = ButtonId.event_id(button_id)
    date_poll_id = ButtonId.date_poll_id(button_id)

    make = fn person_id ->
      with {:ok, _closed} <- server().close_date_poll(event_id, date_poll_id, person_id),
           do: SetupCardChange.event_read_again(event_id, person_id)
    end

    SetupCardChange.make(interaction, person.person_id, Map.put(change(), :make, make))
  end

  # Without the Person, the poll cannot be closed for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _button_id, {:unresolved, _member}),
    do: SetupCardChange.not_made(interaction, change(), :unavailable)

  def handle(interaction, _button_id, :error),
    do: SetupCardChange.not_made(interaction, change(), :crashed)

  # What closing the poll says, apart from how it is done.
  defp change,
    do: %{
      what: "date poll",
      doing: "closing the date poll",
      done: "closed",
      failure: &ClosePollReply.failure/1,
      card_not_redrawn: ClosePollReply.card_not_redrawn()
    }

  defp server, do: Application.fetch_env!(:bot, :server)
end

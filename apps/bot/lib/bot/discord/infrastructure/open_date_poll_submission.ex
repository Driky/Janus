defmodule Bot.Discord.Infrastructure.OpenDatePollSubmission do
  @moduledoc """
  The handler of a submitted Open date poll form
  (`open_date_poll:<event_id>`, see `Bot.Discord.Domain.DatePollForm`),
  which the setup card's Open date poll button opens. The form was opened
  from the setup card, or from the Try again under a refusal beside it,
  so the submission is acknowledged with a deferred update (type 6) of
  the message it was opened from. Once the interaction handling resolved
  the acting Person, it asks the server to open the date poll for that
  Person (the port's `open_date_poll`, `POST /api/events/{id}/date-polls`,
  `openDatePoll`), which answers the poll, then reads the event again for
  that Person (`get_event`), picking a date, its tentative date cleared
  and its poll with it, and redraws the message from it as the setup card
  (see `Bot.Discord.Infrastructure.SetupCardChange`): a submission of the
  form Try again opened turns the refusal it was under into the card. The
  server records `DatePollOpened`, from which the bot draws the event's
  post, tagged Picking a date
  (`Bot.Discord.Infrastructure.DatePollOpenedHandler`).

  When the poll is open but the event could not be read again (the
  server client logs why), a private message says the poll is open and
  to refresh the card, and the interaction ends done: the poll is not
  opened again.

  When no poll was opened, the message stays as it was and a private
  message beside it says why, naming the field at fault
  (`Bot.Discord.Domain.DatePollForm.failure/1`), with Try again under it
  for what another submission may put right (`failure_controls/2`) and,
  with it, what the member entered (`entered/3`), which Try again reads
  back to open the form with it
  (`Bot.Discord.Infrastructure.OpenDatePollButton`), the interaction
  ending refused with the reason:
  what the bot cannot read (a date option, by its line, the duration, the
  deadline, or no time zone), which never reaches the server; no event
  the Person may see (`:not_found`); a Person who does not organize it
  (`:not_an_organizer`); a draft (`:not_published`); a poll open already
  (`:poll_already_open`), which the second of two submissions racing
  meets too; an event scheduled (`:already_scheduled`), one that took
  place (`:already_took_place`) or is cancelled (`:already_cancelled`); a
  zone the server does not know (`:unknown_time_zone`); a duration it
  refuses (`:refused_duration`); how many date options there are
  (`{:refused_options, why}`), one of them, past, repeated or skipped by
  the zone's clocks (`{:refused_option, index, why}`), or the deadline,
  past or not before the first date option (`{:refused_deadline, why}`),
  each in the server's words; the server unreachable or failing, or the
  Person not resolved (`:unavailable`); the server refusing
  (`:rejected`); or a crash in the bot (`:crashed`, logged without its
  arguments).
  """

  @behaviour Bot.Discord.Infrastructure.ModalHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DatePollForm
  alias Bot.Discord.Infrastructure.SetupCardChange

  @impl Bot.Discord.Infrastructure.ModalHandler
  def acknowledgement(_interaction, _form_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ModalHandler
  def handle(interaction, form_id, {:resolved, _member, person}) do
    event_id = ButtonId.event_id(form_id)

    # The form is read inside the change's guarded step, so a crash
    # reading it is answered and logged without what the member typed.
    # What the bot cannot read never reaches the server.
    make = fn person_id ->
      typed = SetupCardChange.submitted(interaction)
      picked = SetupCardChange.picked(interaction)

      with {:ok, poll} <- DatePollForm.read(typed, picked),
           {:ok, _opened} <-
             server().open_date_poll(event_id, %{person_id: person_id, poll: poll}),
           do: event_read_again(event_id, person_id)
    end

    change = interaction |> change(event_id) |> Map.put(:make, make)
    SetupCardChange.make(interaction, person.person_id, change)
  end

  # Without the Person, no poll can be opened for them; the server client
  # and ActingPerson logged why. An unresolved Person is the server's
  # failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, form_id, {:unresolved, _member}),
    do: not_opened(interaction, form_id, :unavailable)

  def handle(interaction, form_id, :error),
    do: not_opened(interaction, form_id, :crashed)

  defp not_opened(interaction, form_id, reason) do
    change = change(interaction, ButtonId.event_id(form_id))
    SetupCardChange.not_made(interaction, change, reason)
  end

  # The poll is open whatever this read answers: an event not read, which
  # the server client logged, is no reason to say it is not.
  defp event_read_again(event_id, person_id) do
    with {:error, _logged} <- server().get_event(event_id, person_id),
         do: :made_event_unread
  end

  # What opening the poll says, apart from how it is done.
  defp change(interaction, event_id),
    do: %{
      what: "date poll",
      doing: "opening the date poll",
      done: "opened",
      failure: &DatePollForm.failure/1,
      failure_controls: &DatePollForm.failure_controls(&1, event_id),
      failure_shows: &entered(interaction, &1),
      card_not_redrawn: DatePollForm.card_not_redrawn()
    }

  # What the member entered, to show under a refusal that offers Try
  # again, which reads it back from there: the member sees it, privately,
  # and no log line holds it. A form the bot cannot read, the crash
  # `make` met and logged, shows nothing: Try again then opens the form
  # as Open date poll does.
  defp entered(interaction, reason) do
    typed = SetupCardChange.submitted(interaction)
    picked = SetupCardChange.picked(interaction)
    DatePollForm.entered(reason, typed, picked)
  catch
    _kind, _reason -> nil
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end

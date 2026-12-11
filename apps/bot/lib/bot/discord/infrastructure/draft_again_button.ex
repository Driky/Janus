defmodule Bot.Discord.Infrastructure.DraftAgainButton do
  @moduledoc """
  The handler of the Draft again button (`draft_again:<event_id>`, see
  `Bot.Discord.Domain.SetupCard`), on the private reply to a publish
  refused because the draft's start has passed, and on the setup card of
  such a draft: it opens the form of the draft's mode
  (`Bot.Discord.Infrastructure.DraftEventModal`) prefilled from the draft,
  its title, description, duration and time zone, its start left empty
  for the member to type, under that Draft again form's own custom ID,
  tied to the draft: the New event form under `draft_again:<event_id>`
  for a fixed date, and the Call for interest form under
  `draft_again_call_for_interest:<event_id>` for a call for interest (see
  `Bot.Discord.Domain.DraftEventForm.draft_again_form/3`). A member who
  drafts a call for interest with no date from it empties the prefilled
  duration too, or the submission is refused as a duration with no start.
  Its submission is drafted as a new event's form is, in the draft's
  mode (`Bot.Discord.Infrastructure.DraftEventSubmission`): a new draft,
  with its own EventId and setup card; the draft drafted again from stays
  a draft. A refused submission's Try again is this button again, so it
  reads the draft again and opens the form prefilled from it, not from
  what the member typed.

  Discord opens a form only as the click's first answer, within its 3
  seconds, so the acknowledgement is the form, and the draft is read
  first, with a short timeout, by the member's Discord user ID. That read
  registers nobody and has no side effect: it is not the resolution of
  the acting Person, which the interaction handling still does after the
  acknowledgement, leaving this handler nothing to do.

  Without the draft no form opens, and the click is answered privately
  instead (interaction response type 4, flag 64): a draft the member may
  not see (gone, or one they do not organize, which the server does not
  tell apart), or one no longer a draft, as any button that no longer
  works (`Bot.Discord.Infrastructure.CustomIdRouting.no_longer_works/1`);
  a read that fails, times out or crashes, that the form could not be
  opened, and why: the server could not be reached or failed, refused,
  or the read crashed in the bot
  (`Bot.Discord.Domain.SetupCard.draft_again_failure/1`).
  The server client logs a failed read, and this module a crash, without
  its arguments. A form that opens ends the click `:done`; a draft that
  no longer works ends it `{:refused, :not_found}` or `{:refused,
  :not_a_draft}`, and a failed read `{:refused, :unavailable}`,
  `{:refused, :rejected}` or `{:refused, :crashed}`.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.DraftEventForm
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.Crash
  alias Bot.Discord.Infrastructure.CustomIdRouting
  alias Bot.Discord.Infrastructure.DraftEventModal
  alias Bot.Discord.Infrastructure.PrivateAnswer

  require Logger

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, button_id) do
    event_id = ButtonId.event_id(button_id)

    case draft_again_defaults(interaction, event_id) do
      {:ok, defaults} ->
        {mode, prefill} = Map.pop!(defaults, :mode)

        form =
          mode
          |> DraftEventForm.draft_again_form(event_id, prefill)
          |> DraftEventModal.response()

        {:answered, form, :done}

      # A draft the member may not see (gone, or one they do not organize,
      # which the server does not tell apart), or one published or
      # cancelled since: the button leads nowhere any more.
      {:error, reason} when reason in [:not_found, :not_a_draft] ->
        {:answered, CustomIdRouting.no_longer_works("button"), {:refused, reason}}

      # No form opens without the draft it is prefilled from: the member is
      # told so, privately, and why.
      {:error, reason} when reason in [:unavailable, :rejected, :crashed] ->
        answer = PrivateAnswer.response(SetupCard.draft_again_failure(reason))
        {:answered, answer, {:refused, reason}}
    end
  end

  # The server client logs a failed call; a crash is logged here, without
  # the arguments its stack frames carry.
  defp draft_again_defaults(interaction, event_id) do
    %{user_id: user_id} = ActingMember.ids(interaction)
    server().draft_again_defaults(user_id, event_id)
  catch
    kind, reason ->
      crash = Crash.format_without_arguments(kind, reason, __STACKTRACE__)

      Logger.error(
        "Opened no form for the button interaction #{interaction.id}: reading the draft " <>
          "to draft again from crashed: #{crash}"
      )

      {:error, :crashed}
  end

  defp server, do: Application.fetch_env!(:bot, :server)
end

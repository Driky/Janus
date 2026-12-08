defmodule Bot.Discord.Infrastructure.DraftAgainButton do
  @moduledoc """
  The handler of the Draft again button (`draft_again:<event_id>`, see
  `Bot.Discord.Domain.SetupCard`), on the private reply to a publish
  refused because the draft's start has passed, and on the setup card of
  such a draft: it opens the New event form
  (`Bot.Discord.Infrastructure.DraftEventModal`) prefilled from the draft,
  its title, description, duration and time zone, its start left empty
  for the member to type. Its submission is a New event submission
  (`Bot.Discord.Infrastructure.DraftEventSubmission`): a new draft, with
  its own EventId and setup card; the draft drafted again from stays a
  draft.

  Discord opens a form only as the click's first answer, within its 3
  seconds, so the acknowledgement is the form, and the draft is read
  first, with a short timeout, by the member's Discord user ID. That read
  registers nobody and has no side effect: it is not the resolution of
  the acting Person, which the interaction handling still does after the
  acknowledgement, leaving this handler nothing to do.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ActingMember
  alias Bot.Discord.Infrastructure.CustomIdRouting
  alias Bot.Discord.Infrastructure.DraftEventModal

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def acknowledgement(interaction, button_id) do
    %{user_id: user_id} = ActingMember.ids(interaction)

    case server().draft_again_defaults(user_id, ButtonId.event_id(button_id)) do
      {:ok, defaults} ->
        DraftEventModal.response(defaults)

      # A draft the member may not see (gone, or one they do not organize,
      # which the server does not tell apart), or one published or
      # cancelled since: the button leads nowhere any more.
      {:error, reason} when reason in [:not_found, :not_a_draft] ->
        CustomIdRouting.no_longer_works("button")
    end
  end

  # The form is the answer: its submission is another interaction.
  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(_interaction, _button_id, _resolution), do: :ok

  defp server, do: Application.fetch_env!(:bot, :server)
end

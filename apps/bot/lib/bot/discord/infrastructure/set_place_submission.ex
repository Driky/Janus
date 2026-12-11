defmodule Bot.Discord.Infrastructure.SetPlaceSubmission do
  @moduledoc """
  The handler of a submitted Set place form (`set_place:<event_id>`, see
  `Bot.Discord.Domain.PlaceForm`).
  """

  @behaviour Bot.Discord.Infrastructure.ModalHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.PlaceForm
  alias Bot.Discord.Domain.SetupCard
  alias Bot.Discord.Infrastructure.SetupCardMessage

  @impl Bot.Discord.Infrastructure.ModalHandler
  def acknowledgement(_interaction, _form_id), do: {:answer_later, %{type: 6}}

  @impl Bot.Discord.Infrastructure.ModalHandler
  def handle(interaction, form_id, {:resolved, _member, person}) do
    request = %{person_id: person.person_id, place: PlaceForm.read(submitted(interaction))}

    case server().set_place(ButtonId.event_id(form_id), request) do
      {:ok, event} ->
        edit = event |> SetupCard.card(DateTime.utc_now()) |> SetupCardMessage.edit()
        {:ok, _message} = discord_api().edit_interaction_response(interaction, edit)
        :done

      {:error, reason} ->
        say_not_set(interaction, reason)
    end
  end

  # Without the Person, the place cannot be set for them; the server
  # client and ActingPerson logged why. An unresolved Person is the
  # server's failure, and `:error` a crash of the resolution in the bot.
  def handle(interaction, _form_id, {:unresolved, _member}),
    do: say_not_set(interaction, :unavailable)

  def handle(interaction, _form_id, :error), do: say_not_set(interaction, :crashed)

  defp say_not_set(interaction, reason) do
    message = %{content: PlaceForm.failure(reason), flags: 64}
    {:ok, _message} = discord_api().create_followup_message(interaction, message)
    {:refused, reason}
  end

  # What the member typed, by each text input's custom ID: Discord hands a
  # form back as action rows of one text input each.
  defp submitted(interaction) do
    for row <- interaction.data.components || [],
        input <- row.components || [],
        into: %{},
        do: {input.custom_id, input.value || ""}
  end

  defp server, do: Application.fetch_env!(:bot, :server)

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end

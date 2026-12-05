defmodule Bot.Discord.Infrastructure.StartHereButtons do
  @moduledoc """
  The handler of the clicks on the Start here post's buttons, New event
  and My to-do list (their actions are `Bot.Discord.Domain.StartHere`'s),
  until the stories
  that draft an event and open the to-do list replace it, keeping the
  actions. Each click is answered privately, honestly, that what the
  button opens is not ready yet, rather than that the button no longer
  works; then, like every interaction, it resolves the acting Person
  (`Bot.Discord.Infrastructure.ActingPerson`). An answer Discord refuses is
  logged as an error, and the click goes no further.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Domain.StartHere
  alias Bot.Discord.Infrastructure.ActingPerson

  require Logger

  # Each action's name for the log, and its answer.
  @answers %{
    StartHere.new_event_action() =>
      {"New event interaction",
       "Creating an event is not ready yet. It is coming in a next version of Janus."},
    StartHere.my_to_do_list_action() =>
      {"My to-do list interaction",
       "Your to-do list is not ready yet. It is coming in a next version of Janus."}
  }

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id) do
    {subject, content} = Map.fetch!(@answers, ButtonId.action(button_id))

    # Seen only by the member who clicked (interaction response type 4,
    # message flag EPHEMERAL).
    response = %{type: 4, data: %{content: content, flags: 64}}

    case discord_api().create_interaction_response(interaction, response) do
      {:error, reason} ->
        Logger.error("Could not answer the #{subject} #{interaction.id}: #{inspect(reason)}")

      # {:ok}, or, with Discord's 200 instead of its usual 204, {:ok, body}.
      _answered ->
        _resolution = ActingPerson.resolve(interaction)
        :ok
    end
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end

defmodule Bot.Discord.Infrastructure.StartHereButtons do
  @moduledoc """
  The handler of the clicks on the Start here post's buttons, New event
  (`new_event`) and My to-do list (`my_to_do_list`), until the stories
  that draft an event and open the to-do list replace it, keeping the
  actions. Each click is answered privately, honestly, that what the
  button opens is not ready yet, rather than that the button no longer
  works.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Domain.ButtonId
  alias Bot.Discord.Infrastructure.ActingPerson

  @not_ready %{
    "new_event" => "Creating an event is not ready yet. It is coming in a next version of Janus.",
    "my_to_do_list" =>
      "Your to-do list is not ready yet. It is coming in a next version of Janus."
  }

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, button_id) do
    # Seen only by the member who clicked (interaction response type 4,
    # message flag EPHEMERAL).
    content = Map.fetch!(@not_ready, ButtonId.action(button_id))
    response = %{type: 4, data: %{content: content, flags: 64}}
    {:ok} = discord_api().create_interaction_response(interaction, response)
    _resolution = ActingPerson.resolve(interaction)
    :ok
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end

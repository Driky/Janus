defmodule Bot.Discord.Infrastructure.ButtonRouter do
  @moduledoc """
  Routes a button click to the handler of its action. The click's custom ID
  alone decides the route (see `Bot.Discord.Domain.ButtonId`): the bot
  holds no state, so a button posted before a restart works after it.
  """

  alias Bot.Discord.Domain.ButtonId
  alias Nostrum.Struct.Interaction

  @typedoc "Which `ButtonHandler` answers the clicks of each action."
  @type routes :: %{String.t() => module()}

  @routes %{}

  # Seen only by the member who clicked (interaction response type 4,
  # message flag EPHEMERAL).
  @no_longer_works_response %{
    type: 4,
    data: %{content: "This button no longer works.", flags: 64}
  }

  @doc "Hands the click `interaction` to the handler of its action in `routes`."
  @spec route(Interaction.t(), routes()) :: :ok
  def route(interaction, routes \\ @routes) do
    with {:ok, button_id} <- ButtonId.decode(interaction.data.custom_id),
         {:ok, handler} <- Map.fetch(routes, button_id.action) do
      handler.handle(interaction, button_id)
    else
      _no_route -> answer_no_longer_works(interaction)
    end
  end

  defp answer_no_longer_works(interaction) do
    _result = discord_api().create_interaction_response(interaction, @no_longer_works_response)
    :ok
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end

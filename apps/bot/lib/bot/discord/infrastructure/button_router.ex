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

  @doc "Hands the click `interaction` to the handler of its action in `routes`."
  @spec route(Interaction.t(), routes()) :: :ok
  def route(interaction, routes \\ @routes) do
    {:ok, button_id} = ButtonId.decode(interaction.data.custom_id)
    handler = Map.fetch!(routes, button_id.action)
    handler.handle(interaction, button_id)
  end
end

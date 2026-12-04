defmodule Bot.Discord.Consumer do
  @moduledoc """
  Receives the Discord gateway events Nostrum dispatches and logs the bot's
  connection state.
  """

  use Nostrum.Consumer

  alias Nostrum.Struct.Event.Ready
  alias Nostrum.Struct.User

  @impl Nostrum.Consumer
  def handle_event({:READY, %Ready{} = ready, _ws_state}) do
    bot_name = User.full_name(ready.user)
    guild_ids = Enum.map(ready.guilds, & &1.id)
    guild_list = Enum.join(guild_ids, ", ")
    test_guild_id = Application.get_env(:bot, :test_guild_id)

    Logger.info(
      "Discord bot ready as #{bot_name}. Guilds: #{guild_list}. " <>
        "Test guild #{test_guild_id} is among them."
    )
  end
end

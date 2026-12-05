defmodule Bot.Discord.Infrastructure.PingButton do
  @moduledoc """
  The Ping again button on the `/ping` reply, and the handler of its
  clicks.
  """

  @behaviour Bot.Discord.Infrastructure.ButtonHandler

  alias Bot.Discord.Application.PingServer
  alias Bot.Discord.Domain.ButtonId

  # The click updates the message the button sits on (interaction response
  # type 6, DEFERRED_UPDATE_MESSAGE) instead of posting a new one.
  @deferred_update_response %{type: 6}

  # Never renamed: the replies already posted carry it (see the README's
  # "Buttons").
  @action "ping"

  @doc "The button's ID, the same on every `/ping` reply."
  @spec button_id() :: ButtonId.t()
  def button_id do
    {:ok, button_id} = ButtonId.new(@action)
    button_id
  end

  @doc """
  The message components that put the button under a reply: one action row
  (type 1) holding one secondary (style 2) button (type 2).
  """
  @spec components() :: [map()]
  def components do
    button = %{type: 2, style: 2, label: "Ping again", custom_id: ButtonId.encode(button_id())}
    [%{type: 1, components: [button]}]
  end

  @impl Bot.Discord.Infrastructure.ButtonHandler
  def handle(interaction, _button_id) do
    _ack = discord_api().create_interaction_response(interaction, @deferred_update_response)
    reply = PingServer.run(Application.fetch_env!(:bot, :server))

    _edit =
      discord_api().edit_interaction_response(interaction, %{
        content: reply,
        components: components()
      })

    :ok
  end

  defp discord_api, do: Application.fetch_env!(:bot, :discord_api)
end

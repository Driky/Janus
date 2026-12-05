defmodule Bot.Discord.Infrastructure.PingButton do
  @moduledoc """
  The Ping again button on the `/ping` reply.
  """

  alias Bot.Discord.Domain.ButtonId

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
end

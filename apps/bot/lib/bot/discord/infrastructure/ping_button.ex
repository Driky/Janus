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
end
